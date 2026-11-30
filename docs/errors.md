# Errors

Errors raised by the gem inherit from `Lucid::Case::Error < StandardError`. Expected outcomes are `failure(...)` results, not errors.

| Error | When | Fix |
|---|---|---|
| `UnexpectedResult` | `act` returned something other than `success` or `failure`: `Users::Create act must return success(...) or failure(...), got :ok`. | Return `success(...)` or `failure(...)`. |
| `UnexpectedResult` | `act` returned `continue` or `skip_to`: `Users::Create act must return success(...) or failure(...); continue and skip_to only work in steps`. | Use steps, or return `success(...)` or `failure(...)`. |
| `UnexpectedResult` | A step returned something other than `continue`, `skip_to`, `success` or `failure`; the steps ended without a final result. | Return one of them. End a pipeline with a step that returns `success(...)` or `failure(...)`. |
| `AmbiguousDefinition` | `act` declared twice in the same class: `Users::Create declares act more than once`. Raised when the class loads. | Declare `act` once. A subclass can override it. |
| `AmbiguousDefinition` | `act` after `step`: `Users::Create declares steps and cannot declare act`. Raised when the class loads. | Pick `act` or steps. |
| `AmbiguousDefinition` | `step` after `act`: `Users::Create declares act and cannot declare step :a`. Raised when the class loads. | Pick `act` or steps. |
| `InvalidKind` | `kind` with something other than `:command`, `:query` or `:subscriber`, or redeclaring a different kind. | Declare the kind once. Do not change it in a subclass of `Command` or `Query`. |
| `SideEffectInQuery` | A query declares `transaction`, `after_success`, `after_failure` or `after_commit`, or `kind :query` comes after them. Raised when the class loads. | Make it a command, or move the side effect to the caller. |
| `CacheOnCommand` | `cache` on a command. | Declare `kind :query` (or inherit from `Query`) before `cache`, or drop `cache`. |
| `UncacheableInput` | A cached query got an input that cannot be keyed, such as an arbitrary object or a lambda. | Pass primitives, hashes and arrays of them, or records. |
| `CacheStoreMissing` | At boot, caching is in use, `perform_caching` is true and the store is `nil` or a `NullStore`. | Set `config.cache_store` to a real store, or set `perform_caching` to false. |
| `MissingCacheScope` | At boot, caching is in use and `cache_scope` is unset. Also at call time when the scope callable returns `nil`. | Set `config.cache_scope` to a callable or `:global`, and never return `nil` from it. |
| `SubscribeOutsideSubscriber` | `subscribe` in a command or a query. Raised when the class loads. | Make the class a `Lucid::Case::Subscriber`. |
| `InvalidSubscription` | A subscription with a target that is not a command, an unknown step, an invalid `on:`, `on:` or `step:` on a custom event, a block without `as:` when deduplication or `ordered:` is on, or `stale_on` outside a query. | Fix the declaration. |
| `EmitOutsideCommand` | `emit` in a query or a subscriber. | Emit from a command. |
| `UnserializableEvent` | The payload of an event cannot be serialized (a lambda, a record that was not saved). | Ask only for primitives and saved records, or return an id and load it in the Subscriber. |
| `MissingEventPayload` | A Subscriber asks for an attribute the event does not carry, or `emits` lists a key the result lacks. Raised where the event is recorded, and at delivery for an old event. | Return the key from the case, add it to the payload of `emits`, or give the attribute a `default:`. |
| `SensitivePayload` | A Subscriber of a Case or Step event asks for a key that matches `filter_parameters`. | Ask for an id and load the data in the Subscriber, or publish it on purpose with `emits ..., payload:`. |
| `InvalidEventPayload` | The `validates` of a Subscriber failed: the payload of the event is wrong. | Fix the emitter; this is a bug, not a business failure. |
| `RelayFailed` | `Lucid::Case::Events.relay_pending` finished a batch in which a transport failed. The message lists the event ids. | Fix the transport; the rows stay pending and the next sweep retries. |

A few errors come from elsewhere:

- `ActiveRecord::ReadOnlyError`: a query tried to write. Make it a command.
- `ArgumentError`: `act` without a block (`act needs a block`), invalid `transaction`, `cache`, `accumulate` or `logging` value, `catch` without classes or a block, a hook without a method or block, a `step` without a block, `skip_to` a step that is not ahead, `fail_if` without a name, a block guard named with `?`, `fail_if` with `as:` and a block, an invalid `with:` or one that includes `:errors`, or `fail_with` with `errors:` in the content. See [Guards](guards.md).
- `NotImplementedError`: a case with no `act` and no steps: `Users::Create must declare act or steps`.
- `NoMethodError`: `fresh` or `stale` on a command.
