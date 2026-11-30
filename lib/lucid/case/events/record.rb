module Lucid
  class Case
    module Events
      # Row of the outbox table.
      class Record < ActiveRecord::Base
        self.abstract_class = false
        self.inheritance_column = nil
        self.record_timestamps = false

        extend ConfiguredTable
        configured_table :table_name

        class << self
          def relayable(now = Time.current)
            where(delivered_at: nil).where("claimed_at IS NULL OR claimed_at < ?", now - Lucid::Case.configuration.events.claim_timeout)
          end
        end

        # @return [Lucid::Case::Event] with a payload that is deserialized when first read
        def to_event
          serialized = payload
          Event.new(id: uuid, kind: kind, name: name, source: source, step: step, type: result_type, success: success,
                    payload: -> { (ActiveJob::Arguments.deserialize([serialized]).first || {}).deep_symbolize_keys },
                    context: (context || {}).deep_symbolize_keys, occurred_at: occurred_at)
        end

        # @return [Lucid::Case::Events::Record] the inserted row
        def self.insert_event!(event)
          stored, = Serializer.dump(event.payload, {})
          create!(uuid: event.id, kind: event.kind.to_s, name: event.name, source: event.source, step: event.step&.to_s,
                  result_type: event.type&.to_s, success: event.success?, payload: stored,
                  context: event.context.as_json, occurred_at: event.occurred_at, created_at: Time.current)
        end
      end
    end
  end
end
