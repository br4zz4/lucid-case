module Lucid
  class Case
    module Events
      # +emits+: declares a named fact a Command publishes when it ends with an outcome (+on:+) or when a step ends (+after:+),
      # with an explicit payload.
      #
      # @example
      #   class Organization::Create < Lucid::Case::Command
      #     emits :organization_created, on: :success, payload: %i[organization]
      #     emits :schema_provisioned, after: :provision_schema, payload: ->(_result) { { organization_id: organization.id } }
      #   end
      module Emitting
        @emitters = Set.new

        class << self
          # @api private
          def emitters
            @emitters
          end

          # @api private
          def clear!
            @emitters = Set.new
          end
        end

        # One declared fact.
        Emission = Struct.new(:name, :on, :after, :payload, keyword_init: true) do
          def matches_result?(result)
            conditions = Array(on)
            conditions.include?(:any) ||
              (result.success? && conditions.include?(:success)) ||
              (!result.success? && conditions.include?(:failure)) ||
              conditions.include?(result.type)
          end

          def payload_for(command, content, result)
            return command.instance_exec(result, &payload) if payload.respond_to?(:call)

            payload.each_with_object({}) do |key, memo|
              unless content.key?(key)
                raise Error::MissingEventPayload,
                      "#{command.class.name} declares emits #{name.inspect} with payload #{key.inspect}, but the result carries #{content.keys.inspect}"
              end
              memo[key] = content[key]
            end
          end
        end

        module ClassMethods
          # @param name [Symbol] the event name, subscribed with +subscribe :name+
          # @param on [Symbol, Array<Symbol>, nil] +:success+, +:failure+, +:any+ or failure types
          # @param after [Symbol, nil] a step: the event is published when it ends with +continue+ or +skip_to+
          # @param payload [Array<Symbol>, #call] keys of the result (or of the content accumulated until the step), or a block run in the case
          # @raise [ArgumentError] unless exactly one of +on:+ and +after:+ is given
          def emits(name, payload: [], on: nil, after: nil)
            raise ArgumentError, "emits #{name.inspect} needs exactly one of on: or after:" unless on.nil? ^ after.nil?
            raise ArgumentError, "emits #{name.inspect} payload must be an Array of Symbols or a callable" unless payload.respond_to?(:call) || (payload.is_a?(Array) && payload.all?(Symbol))

            declare_side_effect!("emits")
            conditions = on.nil? ? nil : Array(on)
            raise Error::InvalidSubscription, "emits #{name.inspect}: on: needs Symbols, got #{on.inspect}" if conditions && (conditions.empty? || !conditions.all?(Symbol))

            Emitting.emitters << self
            self.event_emissions = (event_emissions + [Emission.new(name: name.to_sym, on: conditions, after: after&.to_sym, payload: payload)]).freeze
          end
        end
      end

      # Checks the declared +emits+ against the registered Subscribers: the step of +after:+ must exist and a payload given
      # as a list must carry every required attribute of the Subscribers of that event.
      #
      # @raise [Lucid::Case::Error::InvalidSubscription]
      def self.verify!
        Emitting.emitters.each do |klass|
          klass.event_emissions.each do |emission|
            if emission.after && klass.step_definitions.none? { |step_name, _| step_name == emission.after }
              raise Error::InvalidSubscription, "#{klass.name} emits #{emission.name.inspect} after step #{emission.after.inspect}, but has no such step"
            end
            next if emission.payload.respond_to?(:call)

            Registry.matching(kind: :custom, name: emission.name.to_s, step: nil, type: nil, success: true).each do |subscription|
              missing = subscription.requested.reject(&:optional).map(&:key) - emission.payload
              next if missing.empty?

              raise Error::InvalidSubscription,
                    "#{subscription.subscriber_id} asks for #{missing.inspect}, but #{klass.name} emits #{emission.name.inspect} with payload " \
                    "#{emission.payload.inspect}. Add the keys to the payload of `emits` or give the attributes a `default:`."
            end
          end
        end
      end
    end
  end
end
