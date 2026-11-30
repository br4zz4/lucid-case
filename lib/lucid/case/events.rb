require "active_job"
require "lucid/case/events/serializer"
require "lucid/case/events/observed_event"
require "lucid/case/events/payload"
require "lucid/case/events/emitting"
require "lucid/case/events/dispatcher"
require "lucid/case/events/inline_store"
require "lucid/case/events/log"
require "lucid/case/events/recorder"
require "lucid/case/events/observation"
require "lucid/case/events/record"
require "lucid/case/events/outbox_store"
require "lucid/case/events/relay"
require "lucid/case/events/transports/active_job"
require "lucid/case/events/deduplication"
require "lucid/case/events/cursor"

module Lucid
  class Case
    # Records an Event when a Command ends (Case event), when a step ends (Step event) and for +emit+ and +emits+
    # (Custom event), in the same transaction as the Command's data, but only when some Subscriber wants it.
    #
    # The payload of the Event is what the Subscribers ask for: the union of their +attributes+, taken from the result
    # of the case, the step or the +emit+. The +input+ of the case never goes in an Event.
    #
    # @example
    #   class Payment::Charge < Lucid::Case::Command
    #     emits :limit_reached, on: :over_limit, payload: %i[customer_id]
    #
    #     act do
    #       emit(:credit_limit_reached, customer_id: payment.customer_id) if payment.customer.at_limit?
    #       success(payment: payment)
    #     end
    #   end
    #
    #   class Billing::OnCharged < Lucid::Case::Subscriber
    #     subscribe Payment::Charge
    #     attributes :payment
    #   end
    module Events
      autoload :DeliveryJob, "lucid/case/events/delivery_job"
      autoload :OrderedDeliveryJob, "lucid/case/events/ordered_delivery_job"

      # @api private
      def self.configuration_events
        Lucid::Case.configuration.events
      end

      # @return [#publish] the configured transport
      def self.transport
        configured = Lucid::Case.configuration.events.transport
        configured == :active_job ? Transports::ActiveJob : configured
      end

      # Relays rows left pending (for example after a crash between commit and relay) and purges old delivered rows.
      # Schedule it (cron, solid_queue recurring).
      #
      # @raise [Lucid::Case::Error::RelayFailed] after the whole batch, when a transport failed
      def self.relay_pending(batch_size: 500)
        config = Lucid::Case.configuration
        log = config.logging == :enabled
        failed = []
        last_id = 0
        loop do
          rows = Record.relayable.where("created_at < ?", 1.minute.ago).where("id > ?", last_id).order(:id).limit(batch_size).pluck(:id, :uuid)
          break if rows.empty?

          last_id = rows.last.first
          failed.concat(Relay.relay(rows.map(&:last), log: log))
        end
        purge if config.events.purge == :enabled
        raise Error::RelayFailed, "transport failed for events: #{failed.join(', ')}" if failed.any?
      end

      # @api private
      # @return [ActiveRecord::Relation] outbox rows that may match one of +subscriptions+ (by kind, name and step)
      def self.rows_for(subscriptions)
        subscriptions.map { |item| Record.where(kind: item.kind.to_s, name: item.target_name, step: item.step&.to_s) }.reduce(:or)
      end

      # @api private
      def self.ordered_pending_ids
        by_subscriber = Registry.subscriptions.select(&:ordered).group_by(&:subscriber_id)
        by_subscriber.filter_map do |subscriber_id, subscriptions|
          floor = Cursor.find_by(subscriber: subscriber_id)&.last_event_id || 0
          rows_for(subscriptions).where("id > ?", floor).select(:id)
        end.reduce(:or)
      end

      # Deletes delivered rows older than +config.events.retention+ (and old deduplication marks), keeping the rows
      # an ordered subscriber still has to process. Called by +relay_pending+ when +config.events.purge+ is enabled.
      def self.purge
        config = Lucid::Case.configuration
        scope = Record.where.not(delivered_at: nil).where("delivered_at < ?", Time.current - Lucid::Case.configuration.events.retention)
        pending = ordered_pending_ids
        scope = scope.where.not(id: pending) if pending
        scope.delete_all
        return unless config.events.deduplication == :enabled

        DeliveryRecord.where("created_at < ?", Time.current - config.events.retention).delete_all
      end

      def self.included(base)
        base.extend(ClassMethods)
        base.extend(Emitting::ClassMethods)
        base.class_attribute :event_emissions, instance_accessor: false, instance_predicate: false, default: [].freeze
      end

      module ClassMethods
      end

      private

      # Records a Custom event, published after the transaction commits, with the keys the Subscribers ask for.
      #
      # @raise [Lucid::Case::Error::EmitOutsideCommand] when the case is not a Command
      def emit(name, **content)
        raise Error::EmitOutsideCommand, "#{self.class.name} is a #{self.class.kind}: only Commands can emit events" unless self.class.command?

        lucid_trigger_stale(kind: :custom, name: name.to_s, step: nil, type: nil, success: true, input: {}, content: content)
        lucid_observe(kind: :custom, name: name.to_s, step: nil, type: nil, success: true, input: {}, content: content, result: nil)
        lucid_publish(kind: :custom, name: name.to_s, step: nil, type: nil, success: true, content: content)
      end

      def lucid_record_case_event(result)
        return unless self.class.command?

        name = Events.event_name(self.class)
        lucid_trigger_stale(kind: :case, name: name, step: nil, type: result.type, success: result.success?, input: attribute_values, content: result.content)
        lucid_observe(kind: :case, name: name, step: nil, type: result.type, success: result.success?, input: attribute_values, content: result.content, result: result)
        lucid_publish(kind: :case, name: name, step: nil, type: result.type, success: result.success?, content: result.content, sensitive: true)
        lucid_publish_emissions(result)
      end

      def lucid_record_step_event(name, outcome, accumulated = {})
        return unless self.class.command?
        return unless outcome.is_a?(Result) || outcome.is_a?(Stepped::Directive)
        return if outcome.is_a?(Result) && outcome.failure?

        event_name = Events.event_name(self.class)
        lucid_trigger_stale(kind: :step, name: event_name, step: name, type: :ok, success: true, input: attribute_values, content: outcome.content)
        lucid_observe(kind: :step, name: event_name, step: name, type: :ok, success: true, input: attribute_values, content: outcome.content, result: outcome)
        type = outcome.is_a?(Result) ? outcome.type : :ok
        lucid_publish(kind: :step, name: event_name, step: name, type: type, success: true, content: outcome.content, sensitive: true)
        lucid_publish_step_emissions(name, accumulated.merge(outcome.content)) if outcome.is_a?(Stepped::Directive)
      end

      def lucid_observe(kind:, name:, step:, type:, success:, input:, content:, result:)
        return unless Observation.observed?

        context = Lucid::Case.configuration.events.context&.call || {}
        event = ObservedEvent.new(id: SecureRandom.uuid, kind: kind, name: name, source: self.class.name, step: step, type: type, success: success,
                                  input: input, content: content, context: context, occurred_at: Time.current)
        Observation.notify(event: event, command: self, result: result)
      end

      def lucid_trigger_stale(kind:, name:, step:, type:, success:, input:, content:)
        subscriptions = Registry.matching(kind: kind, name: name, step: step, type: type, success: success, in_process: true)
        return if subscriptions.empty?

        event = ObservedEvent.new(id: SecureRandom.uuid, kind: kind, name: name, source: self.class.name, step: step, type: type, success: success,
                                  input: input, content: content, context: {}, occurred_at: Time.current)
        ActiveRecord.after_all_transactions_commit { subscriptions.each { |subscription| subscription.handler.call(event) } }
      end

      # Records the Event when a Subscriber wants it (or a test is capturing), with the payload they ask for.
      def lucid_publish(kind:, name:, step:, type:, success:, content:, sensitive: false)
        subscriptions = Registry.matching(kind: kind, name: name, step: step, type: type, success: success)
        return if subscriptions.empty? && !Recorder.capturing?

        payload = Payload.requested(subscriptions, content, event: name, source: self.class.name, sensitive: sensitive)
        lucid_record_event(kind: kind, name: name, type: type, success: success, payload: payload, step: step)
      end

      def lucid_publish_emissions(result)
        self.class.event_emissions.each do |emission|
          next unless emission.on && emission.matches_result?(result)

          lucid_publish_emission(emission, result.content, result)
        end
      end

      def lucid_publish_step_emissions(step_name, content)
        self.class.event_emissions.each do |emission|
          lucid_publish_emission(emission, content, nil) if emission.after == step_name
        end
      end

      def lucid_publish_emission(emission, content, result)
        subscriptions = Registry.matching(kind: :custom, name: emission.name.to_s, step: nil, type: nil, success: true)
        return if subscriptions.empty? && !Recorder.capturing?

        payload = emission.payload_for(self, content, result)
        Payload.check_declared(subscriptions, payload, event: emission.name.to_s, source: self.class.name)
        lucid_record_event(kind: :custom, name: emission.name.to_s, type: nil, success: true, payload: payload)
      end

      def lucid_record_event(kind:, name:, type:, success:, payload:, step: nil)
        config = Lucid::Case::Events.configuration_events
        context = config.context&.call || {}
        event = lucid_build_event(kind, name, step, type, success, payload, context)
        (@lucid_recorded_events ||= []) << event
        lucid_log(Events::Log.recorded(event))
        return Recorder.record(event) if Recorder.capturing?

        config.store == :inline ? InlineStore.record(event) : OutboxStore.record(event, log: self.class.logging?)
        event
      end

      def lucid_build_event(kind, name, step, type, success, payload, context)
        payload, context = lucid_round_trip(payload, context)
        Event.new(id: SecureRandom.uuid, kind: kind, name: name, source: self.class.name, step: step, type: type, success: success,
                  payload: payload, context: context, occurred_at: Time.current)
      rescue ActiveJob::SerializationError => error
        lucid_log(Events::Log.not_recorded(name), level: :error) unless self.class.transactional?
        raise Error::UnserializableEvent, "event #{name.inspect} of #{self.class.name} has a payload that cannot be serialized: #{error.message}"
      end

      def lucid_round_trip(payload, context)
        Serializer.round_trip(payload, context)
      rescue ActiveJob::DeserializationError
        Serializer.dump(payload, context)
        [Serializer.normalize(payload), Serializer.normalize(context)]
      end

      def lucid_log_events_kept
        return if self.class.transactional? || @lucid_recorded_events.blank?

        lucid_log(Events::Log.kept_after_raise(@lucid_recorded_events), level: :warn)
      end
    end
  end
end
