# Changelog

## 1.1.0

`Result#errors` and `Result::Error`.

- `result.errors` returns a `Lucid::Case::Result::Error` that wraps the `errors` of the result (never `nil`) and delegates every other method to it, so `result.errors[:name]` still reaches an `ActiveModel::Errors`. `result.errors.messages`, or `Lucid::Case::Result::Error.messages(result)`, returns the failure messages as `Array<String>` whatever the shape: `ActiveModel::Errors` gives `full_messages`, an Array gives each item as a String, and a result without `errors` (or a success) gives `[]`. `result[:errors]` is unchanged.

Upgrading from 1.0.0: bump the tag. `result[:errors]` is unchanged. Also released as 0.6.0 on top of 0.5.0 (`call!` still works there) for gradual migrations.

## 1.0.0

`call!` is gone.

- Removed: `call!`. A case declares its body with `act do ... end` (or `step`s). A case with neither raises `NotImplementedError` ("must declare act or steps"); a leftover `def call!` is an ordinary unused method. Also removed: `Lucid::Case.deprecator`, the deprecation warning and `Rails.application.deprecators[:lucid_case]`.
- `act` and `step` no longer check for `call!`: only `act` with `step`, and `act` twice, raise `AmbiguousDefinition`.
- `call!` was deprecated in 0.5.0; see "From `call!` to `act`" in the migration guide.

Upgrading from 0.5.0: replace each `def call! ... end` with `act do ... end` (an early `return` keeps working) and remove any `Rails.application.deprecators[:lucid_case]` configuration. To migrate gradually, stay on the `v0.5.0` tag, where `call!` still works and warns once per class, clear the warnings, then bump to 1.0.0.

## 0.5.0

The `act` macro.

- `act do ... end` declares the body of a case as a single block, the one-step sibling of `step`. It works in commands, queries and subscribers, runs as a method of the case (an early `return` works), and must return `success`, `failure` or the result of another case (`continue` and `skip_to` raise `UnexpectedResult`). It records no step log and no step event. Declaring `act` together with `step`, with `call!`, or twice raises `AmbiguousDefinition`; a subclass can redeclare the `act` of its parent.
- `call!` is deprecated and will be removed in 1.0. Defining it emits one deprecation warning per class through `Lucid::Case.deprecator`, registered as `Rails.application.deprecators[:lucid_case]`. It keeps working.
- A case with no `act`, no steps and no `call!` raises `NotImplementedError` with "must declare act or steps".
- The docs now write `act` or steps, with `catch` and `finally` after the body.

Upgrading from 0.4.0: bump the tag and `bundle install`. Nothing breaks. To clear the warning, replace `def call! ... end` with `act do ... end` (there is no `super`), or silence it with `Rails.application.deprecators[:lucid_case].behavior = :silence`.

## 0.4.0

Synchronous event observers.

- `config.events.observers`: callables `(event:, command:, result:)` run where each case, custom and step event is born, inside the transaction of a success and after the rollback of a failure or guard, independent of `recording` and the store. `events :disabled` silences them for a Command; an observer that raises rolls back a transactional Command.

Upgrading from 0.3.1: bump the tag and `bundle install`. Nothing changes until an observer is registered.

## 0.3.1

The delivery jobs load on first use.

- `Lucid::Case::Events::DeliveryJob` and `OrderedDeliveryJob` are autoloaded. Before, requiring the gem loaded `ActiveJob::Base` during `Bundler.require`, so a custom queue adapter defined in an initializer was not yet available when `config.active_job.queue_adapter` was applied (`uninitialized constant ActiveJob::QueueAdapters::<Name>Adapter`).

Upgrading from 0.3.0: bump the tag and `bundle install`.

## 0.3.0

Fail-fast guards.

- `fail_if :predicate?` (or `fail_if(:type) { ... }`) ends a case with `failure(type, errors: [message])` before the body runs, with `as:`, `message:` and `with:`.
- `fail_with(:type, **content)` builds the same failure inside the body.
- The message is read from I18n by convention: `<case>.<type>`, then `lucid_case.failures.<type>`, then `type.to_s.humanize`.
- Guards run after `validates`, in declaration order, and the first one that holds wins. Logging shows which guard held.

Upgrading from 0.2.0: bump the tag and `bundle install`. Nothing changes until a case declares `fail_if`.

## 0.2.0

Events.

- `Lucid::Case::Subscriber` kind and `subscribe` (class macro, external call and `Lucid::Case.subscribe(..., as:) { }`), with `on:`, `step:` and `ordered:`.
- Case events for every recording Command, custom events with `emit`, step events for subscribed steps, `event_payload` and `events :enabled|:disabled`.
- `Lucid::Case::Event` and `config.events`.
- Transactional outbox (`lucid_case_events`), relay after commit, `Lucid::Case::Events.relay_pending` with retention and purge, `:inline` store, `:active_job` transport and custom transports (`publish(event)`).
- Opt-in deduplication of deliveries and ordered delivery per subscription.
- `stale_on` to drop query cache entries when an event happens.
- Event logging, `Lucid::Case::TestHelpers` and RSpec matchers (`lucid/case/rspec`), and `rails g lucid:case:events`.
- `activejob` is now a dependency.

Upgrading from 0.1.0: bump the tag and `bundle install`. Nothing changes until you turn events on: `config.events.recording` is `:disabled` by default. To use them, run `bin/rails g lucid:case:events`, migrate, and schedule `Lucid::Case::Events.relay_pending`.

## 0.1.0

Initial release.

- `Lucid::Case` base class with `attributes`, `.call`, `call!`, `success` and `failure`.
- `Lucid::Case::Result` with `type`, `content`, `[]`, `on_success`, `on_failure`, pattern matching and cache metadata.
- ActiveModel validations (`failure(:invalid_attributes, errors:)`) and `KindValidator` (`validates :x, kind: Hash`).
- `kind :command | :query`, `Lucid::Case::Command` (transactional by default, `transaction :disabled`) and `Lucid::Case::Query` (writes blocked with `while_preventing_writes`).
- Hooks: `after_success`, `after_failure`, `after_commit`.
- `step`, `continue`, `skip_to` and `catch`, with configurable content accumulation (`accumulate :enabled|:disabled`, `config.accumulate`).
- Opt-in cache for Queries: `cache`, `fresh`, `stale` (by inputs, by attribute names, or everything), `version`, `cached_at` / `expires_at`.
- `Lucid::Case.configure`, Railtie boot validation and `rails g lucid:case:install`.
- `call.lucid_case` instrumentation event.
- Optional logging of calls, steps, caught exceptions and results (`config.logging`, `logging :enabled|:disabled, values:` per case, keys only unless values are enabled), and `logger.info/warn/error/debug` inside cases.
- `finally(:name) { ... }`: cleanup that always runs after the case.
