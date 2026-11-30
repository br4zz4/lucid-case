module Lucid
  class Case
    # Declares the body of a case as a single block, the one-step alternative to +step+.
    #
    # The block becomes a method of the case, so +return+ ends it early like in a method, and it
    # must return +success+ / +failure+ (or the Result of another case). A case has one +act+ or steps, never both.
    #
    # @example
    #   class Users::Create < Lucid::Case::Command
    #     attributes :params
    #
    #     act do
    #       user = User.new(params)
    #       user.save ? success(user: user) : failure(:invalid, errors: user.errors)
    #     end
    #
    #     catch(StandardError) { |ctx| failure(:error, error: ctx.error.message) }
    #   end
    module Acting
      def self.included(base)
        base.extend(ClassMethods)
        base.class_attribute :act_definition, instance_accessor: false, instance_predicate: false, default: nil
      end

      module ClassMethods
        # Declares the body of the case.
        #
        # @raise [ArgumentError] without a block
        # @raise [Lucid::Case::Error::AmbiguousDefinition] when the case already declares act, steps or call!
        def act(&block)
          raise ArgumentError, "act needs a block" unless block
          label = name || inspect
          raise Error::AmbiguousDefinition, "#{label} declares act more than once" if @lucid_act_declared
          raise Error::AmbiguousDefinition, "#{label} declares steps and cannot declare act" if step_definitions.any?
          raise Error::AmbiguousDefinition, "#{label} defines call! and cannot declare act" if instance_method(:call!).owner != Lucid::Case

          @lucid_act_declared = true
          define_method(:lucid_act_body, &block)
          private :lucid_act_body
          self.act_definition = block
        end

        # @return [Boolean] whether this case declares its body with +act+
        def acting?
          !act_definition.nil?
        end

        # @api private
        def method_added(method_name)
          super
          return unless method_name == :call! && self != Lucid::Case && !@lucid_call_deprecation_warned
          return if act_definition || step_definitions.any?

          @lucid_call_deprecation_warned = true
          Lucid::Case.deprecator.warn(
            "#{name || inspect} defines call!, which is deprecated and will be removed in lucid-case 1.0; " \
            "declare the body with act do ... end"
          )
        end
      end

      private

      def lucid_run_act
        outcome = lucid_act_body
        return outcome unless outcome.is_a?(Stepped::Directive)

        raise Error::UnexpectedResult,
              "#{self.class.name} act must return success(...) or failure(...); continue and skip_to only work in steps"
      end
    end
  end
end
