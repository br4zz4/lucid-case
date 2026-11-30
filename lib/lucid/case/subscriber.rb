module Lucid
  class Case
    # A Case that reacts to Events. Transactional like a Command, it never produces Events of its own.
    #
    # Its +attributes+ (except +event+) are the payload it asks for: they are filled from +event.payload+, are required
    # unless they have a +default:+, and are what the Command records in the Event.
    #
    # @example
    #   class Billing::OnEnrollmentApproved < Lucid::Case::Subscriber
    #     subscribe Enrollment::Approve
    #     attributes :enrollment
    #
    #     act do
    #       Billing::StartInvoice.call(enrollment: enrollment)
    #       success
    #     end
    #   end
    class Subscriber < Case
      kind :subscriber
      attributes :event

      def initialize(input = {})
        input = input.to_h.symbolize_keys
        event = input[:event]
        super(event.respond_to?(:payload) ? lucid_with_payload(input, event) : input)
      end

      private

      def lucid_with_payload(input, event)
        missing = []
        self.class.attribute_definitions.each do |name, default|
          next if name == :event || input.key?(name)

          if event.payload.key?(name)
            input = input.merge(name => event.payload[name])
          elsif default.equal?(Attributes::UNSET)
            missing << name
          end
        end
        return input if missing.empty?

        raise Error::MissingEventPayload,
              "#{self.class.name} asks for #{missing.inspect}, but the event #{event.name.inspect} carries #{event.payload.keys.inspect}. " \
              "Declare them in the emitter (return them from the case, or `emits` with them in the payload) or give the attributes a `default:`."
      end

      def lucid_invalid_attributes_result
        raise Error::InvalidEventPayload, "#{self.class.name} received an invalid payload for #{event&.name.inspect}: #{errors.full_messages.to_sentence}"
      end
    end
  end
end
