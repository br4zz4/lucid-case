module Lucid
  class Case
    module Events
      # Builds and checks the payload of an Event from what the Subscribers ask for.
      #
      # @api private
      module Payload
        module_function

        # @return [Hash] the keys of +content+ that +subscriptions+ ask for (the union of their +attributes+)
        # @raise [Lucid::Case::Error::MissingEventPayload] when a required attribute is not in +content+
        # @raise [Lucid::Case::Error::SensitivePayload] when +sensitive+ and an attribute matches +filter_parameters+
        def requested(subscriptions, content, event:, source:, sensitive:)
          payload = {}
          subscriptions.each do |subscription|
            subscription.requested.each do |request|
              raise_sensitive(subscription, request.key, event, source) if sensitive && sensitive?(request.key)

              if content.key?(request.key)
                payload[request.key] = content[request.key]
              elsif !request.optional
                raise_missing(subscription, request.key, event, source, content.keys)
              end
            end
          end
          payload
        end

        # Checks that the payload an +emits+ declares carries what every Subscriber requires.
        def check_declared(subscriptions, payload, event:, source:)
          subscriptions.each do |subscription|
            subscription.requested.each do |request|
              raise_missing(subscription, request.key, event, source, payload.keys) unless request.optional || payload.key?(request.key)
            end
          end
        end

        def sensitive?(key)
          filter = Lucid::Case.configuration.parameter_filter
          filter.filter({ key.to_sym => "x" })[key.to_sym] != "x"
        end

        def raise_missing(subscription, key, event, source, available)
          raise Error::MissingEventPayload,
                "#{subscription.subscriber_id} asks for #{key.inspect}, but the event #{event.inspect} of #{source} carries #{available.inspect}. " \
                "Return #{key.inspect} from #{source}, declare `emits` with it in the payload, or give the attribute a `default:` in the Subscriber."
        end

        def raise_sensitive(subscription, key, event, source)
          raise Error::SensitivePayload,
                "#{subscription.subscriber_id} asks for #{key.inspect}, which matches filter_parameters and is not published by the event " \
                "#{event.inspect} of #{source}. Prefer asking for an id and loading the data in the Subscriber. If the value must travel, declare it " \
                "in #{source}: `emits :#{event.tr('.', '_')}_published, on: :success, payload: %i[#{key}]` and `subscribe :#{event.tr('.', '_')}_published`."
        end
      end
    end
  end
end
