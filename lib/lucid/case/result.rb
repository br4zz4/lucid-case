module Lucid
  class Case
    # Immutable outcome of a case call.
    #
    # @example
    #   result = Users::Create.call(params: { name: "Ana" })
    #   result.on_success { |r| redirect_to r[:user] }
    #         .on_failure(:invalid_attributes) { |r| render_errors(r[:errors]) }
    class Result
      # @return [Symbol] +:ok+ on success, or the failure type (default +:error+)
      attr_reader :type
      # @return [Hash] the content given to +success+ / +failure+
      attr_reader :content
      # @return [Class, nil] the case class that produced this result
      attr_reader :case_class
      # @return [Time, nil] when a cached result was computed
      attr_reader :cached_at
      # @return [Time, nil] when a cached result expires
      attr_reader :expires_at

      alias data content

      def initialize(success:, type:, content:, case_class: nil, cached_at: nil, expires_at: nil)
        @success = success
        @type = type
        @content = content.dup.freeze
        @case_class = case_class
        @cached_at = cached_at
        @expires_at = expires_at
        freeze
      end

      def success?
        @success
      end

      def failure?
        !@success
      end

      # @return [Boolean] true when this result came from the cache
      def cached?
        !cached_at.nil?
      end

      def [](key)
        content[key]
      end

      def to_h
        content
      end

      # Runs the block when the result is a success. Returns +self+.
      def on_success
        yield self if success?
        self
      end

      # Runs the block when the result is a failure, optionally only for +type+. Returns +self+.
      def on_failure(type = nil)
        yield self if failure? && (type.nil? || type == self.type)
        self
      end

      # Supports pattern matching: +in { type: :not_found, id: }+.
      def deconstruct_keys(_keys)
        content.merge(type: type, success: success?)
      end

      # The +errors+ of a result, read as messages without caring for the shape.
      #
      # Wraps whatever the case put in +errors:+ (an +ActiveModel::Errors+, an Array, a String or nothing)
      # and delegates every other method to it, so field-level access keeps working.
      #
      # @example
      #   result.errors.messages                       # => ["Name can't be blank"]
      #   Lucid::Case::Result::Error.messages(result)  # same, without a receiver
      #   result.errors[:name]                         # delegated to the ActiveModel::Errors
      class Error
        # @param result [Lucid::Case::Result]
        # @return [Array<String>]
        def self.messages(result)
          new(result[:errors]).messages
        end

        # @return [Object, nil] the +errors+ as the case gave them
        attr_reader :original

        def initialize(original)
          @original = original
        end

        # An +ActiveModel::Errors+ gives its +full_messages+, an Array gives each item as a String,
        # a String gives itself, and no errors gives +[]+.
        #
        # @return [Array<String>]
        def messages
          return original.full_messages if original.respond_to?(:full_messages)

          Array(original).map(&:to_s)
        end

        def empty?
          messages.empty?
        end

        def respond_to_missing?(name, include_private = false)
          original.respond_to?(name, include_private) || super
        end

        def method_missing(name, *args, **kwargs, &block)
          return super unless original.respond_to?(name)

          original.public_send(name, *args, **kwargs, &block)
        end
      end

      # @return [Lucid::Case::Result::Error] the +errors+ of this result, never +nil+
      def errors
        Error.new(content[:errors])
      end

      # @api private
      def lucid_with_cache(cached_at:, expires_at:)
        self.class.new(success: success?, type: type, content: content, case_class: case_class,
                       cached_at: cached_at, expires_at: expires_at)
      end

      # @api private
      def with_case_class(klass)
        self.class.new(success: success?, type: type, content: content, case_class: klass,
                       cached_at: cached_at, expires_at: expires_at)
      end

      # @api private
      def merge_content(extra)
        self.class.new(success: success?, type: type, content: extra.merge(content), case_class: case_class,
                       cached_at: cached_at, expires_at: expires_at)
      end
    end
  end
end
