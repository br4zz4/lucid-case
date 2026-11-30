module Lucid
  class Case
    # Base class of every error raised by Lucid::Case itself.
    class Error < StandardError
      # Raised when +act+ (or a step) returns something that is not a Lucid::Case::Result.
      class UnexpectedResult < Error; end

      # Raised at class load time when a case combines +act+ and +step+, or declares +act+ twice.
      class AmbiguousDefinition < Error; end

      # Raised at class load time when +kind+ is unknown or redeclared with another value.
      class InvalidKind < Error; end

      # Raised at class load time when a Query declares transaction or hooks.
      class SideEffectInQuery < Error; end

      # Raised at class load time when a Command declares +cache+.
      class CacheOnCommand < Error; end

      # Raised when a cached Query receives an input that cannot produce a stable cache key.
      class UncacheableInput < Error; end

      # Raised at boot when caching is on and the effective cache store is nil or a NullStore.
      class CacheStoreMissing < Error; end

      # Raised at boot when caching is on and +cache_scope+ was not configured.
      class MissingCacheScope < Error; end

      # Raised at class load time when +subscribe+ is declared outside a Subscriber.
      class SubscribeOutsideSubscriber < Error; end

      # Raised when a subscription has an invalid target, step, +on+ or identity.
      class InvalidSubscription < Error; end

      # Raised when +emit+ is called by a case that is not a Command.
      class EmitOutsideCommand < Error; end

      # Raised when the payload of an Event cannot be serialized.
      class UnserializableEvent < Error; end

      # Raised when a Subscriber asks for an attribute the event does not carry (at recording time, or at delivery for an old event).
      class MissingEventPayload < Error; end

      # Raised when a Subscriber of a Case or Step event asks for an attribute that matches +filter_parameters+.
      class SensitivePayload < Error; end

      # Raised when the validations of a Subscriber fail: the payload of the event is wrong, which is a bug, not a business failure.
      class InvalidEventPayload < Error; end

      # Raised by +relay_pending+ after a batch in which a transport failed.
      class RelayFailed < Error; end
    end
  end
end
