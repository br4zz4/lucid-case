module Lucid
  class Case
    module Events
      # A payload key a Subscriber asks for.
      PayloadRequest = Struct.new(:key, :optional)

      # One registered interest: which Event (+kind+, +target_name+, +step+, +on+) goes to which handler.
      Subscription = Struct.new(:target_name, :kind, :step, :on, :ordered, :subscriber_id, :handler, :in_process, :block_attributes, keyword_init: true) do
        # @return [Array<PayloadRequest>] the payload keys this subscription asks for, each optional when it has a +default:+
        def requested
          if handler.is_a?(Class) && handler.respond_to?(:attribute_definitions)
            handler.attribute_definitions.except(:event).map { |name, default| PayloadRequest.new(name, !default.equal?(Lucid::Case::Attributes::UNSET)) }
          else
            Array(block_attributes).map { |name| PayloadRequest.new(name.to_sym, false) }
          end
        end

        # @return [Boolean] whether this subscription wants an Event with the given traits
        def match?(kind:, name:, step:, type:, success:)
          return false unless self.kind == kind && target_name == name && self.step == step
          return true if kind == :custom

          conditions = Array(on)
          conditions.include?(:any) ||
            (success && conditions.include?(:success)) ||
            (!success && conditions.include?(:failure)) ||
            (!type.nil? && conditions.include?(type.to_sym))
        end
      end
    end
  end
end
