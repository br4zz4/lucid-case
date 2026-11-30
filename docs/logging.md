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
| `AmbiguousDefinition` | `act` in a class (or parent) that defines `call!`: `Users::Create defines call! and cannot declare act`. Raised when the class loads. | Replace `call!` with `act`. |
| `AmbiguousDefinition` | `call!` defined after `act`, in the class or a subclass: `Users::Create declares act and cannot define call!`. Raised when the class loads. | Replace `call!` with `act`. |
| `InvalidKind` | `kind` with something other than `:command`, `:query` or `:subscriber`, or redeclaring a different kind. | Declare the kind once. Do not change it in a subclass of `Command` or `Query`. |
| `SideEffectInQuery` | A query declares `transaction`, `after_success`, `after_failure` or `after_commit`, or `kind :query` comes after them. Raised when the class loads. | Make it a command, or move the side effect to the caller. |
| `CacheOnCommand` | `cache` on a command. | Declare `kind :query` (or inherit from `Query`) before `cache`, or drop `cache`. |
| `UncacheableInput` | A cached query got an input that cannot be keyed, such as an arbitrary object or a lambda. | Pass primitives, hashes and arrays of them, or records. |
| `CacheStoreMissing` | At boot, caching is in use, `perform_caching` is true and the store is `nil` or a `NullStore`. | Set `config.cache_store` to a real store, or set `perform_caching` to false. |
| `MissingCacheScope` | At boot, caching is in use and `cache_scope` is unset. Also at call time when the scope callable returns `nil`. | Set `config.cache_scope` to a callable or `:global`, and never return `nil` from it. |
| `SubscribeOutsideSubscriber` | `subscribe` in a command or a query. Raised when the class loads. | Make the class a `Lucid::Case::Subscriber`. |
| `InvalidSubscription` | A subscription with a target that is not a command, an unknown step, an invalid `on:`, `on:` or `step:` on a custom event, a block without `as:` when deduplication or `ordered:` is on, or `stale_on` outside a query. | Fix the declaration. |
| `EmitOutsideCommand` | `emit` in a query or a subscriber. | Emit from a command. |
| `UnserializableEvent` | The content or input of an event cannot be serialized (a lambda, a record that was not saved). | Pass primitives and saved records, or shape it with `event_payload`. |
| `RelayFailed` | `Lucid::Case::Events.relay_pending` finished a batch in which a transport failed. The message lists the event ids. | Fix the transport; the rows stay pending and the next sweep retries. |

Defining `call!` is not an error but emits one deprecation warning per class through `Lucid::Case.deprecator`: `Users::Create defines call!, which is deprecated and will be removed in lucid-case 1.0; declare the body with act do ... end`. See [Migrating](migrating-from-u-case.md#from-call-to-act).

A few errors come from elsewhere:

- `ActiveRecord::ReadOnlyError`: a query tried to write. Make it a command.
- `ArgumentError`: `act` without a block (`act needs a block`), invalid `transaction`, `cache`, `accumulate` or `logging` value, `catch` without classes or a block, a hook without a method or block, a `step` without a block, or `skip_to` a step that is not ahead.
- `NotImplementedError`: a case with no `act`, no steps and no `call!`: `Users::Create must declare act or steps`.
- `NoMethodError`: `fresh` or `stale` on a command.

## Event lines

Events add a few lines, all through the same switch (see [Events](events.md)):

```
[Lucid::Case] Payment::Charge event "payment.charge" recorded id=6f1c...
[Lucid::Case] Provisioning::Run events kept after raise (no transaction): "provisioning.run" step :start id=2b9e...
[Lucid::Case] event "payment.charge" id=6f1c... relay failed: IOError
```

The switch that counts is the one of the case that recorded the event (recording and the relay right after the commit), of the subscriber (a delivery; a block follows `config.logging`) and `config.logging` for `relay_pending`. A transport that failed, a delivery that gave up and an event already purged log at `error`. Other `error` lines: `event ... has no subscriber <id> registered` (a delivery whose subscriber is no longer declared), `event ... dropped for <id>` (a record in the event was destroyed before delivery) and `ordered delivery to <id> gave up`. With logging off nothing is written; `relay_pending` raises `RelayFailed` and a delivery job lets its last exception rise.
