# Events

A command can publish what happened, and other code can react without the command knowing about it. Events are written in the same transaction as the command's data, so an event exists if and only if the data does.

Events need the outbox tables:

```sh
bin/rails g lucid:case:events
bin/rails db:migrate
```

The generator creates the migrations for `lucid_case_events`, `lucid_case_deliveries` (deduplication) and `lucid_case_cursors` (ordered delivery), and `config/initializers/lucid_case_events.rb` with the `:outbox` store (and `:inline` in the test environment) and every other option commented with its default. There is no switch to turn recording on: a Command records an event only when a Subscriber wants it.

## Choosing

- **Store:** use `:outbox` (default) when an event must not be lost: it survives a crash between the commit and the delivery. Use `:inline` for tests and for apps that do not want the migration: there is no table and it is at-most-once.
- **Case event, `emits` or `emit`:** subscribe to the Case event when the fact is "this command finished" (`Enrollment::Approve`). Use `emits` to name a fact with an explicit payload (also for data that is sensitive on purpose), and `emit` for a fact the result does not tell, like a limit reached halfway through.
- **Subscriber or block:** a `Lucid::Case::Subscriber` when the reaction has logic, needs a transaction or may call commands. A named block (`Lucid::Case.subscribe(..., as:)`) for a one-liner such as enqueueing a job.
- **`stale_on` or subscriber:** to drop a query's cache use `stale_on`, which runs right after the commit in the same process; a subscriber would run later, in a job.

## What an event carries

An event has a **name**, the **type** of the outcome, whether it succeeded, and a **payload**. The payload is what the Subscribers ask for: the union of their `attributes`, taken from the result of the case (or of the step, or of the `emit`). The `input` of the case never goes in an event, and a result key nobody asks for is not stored. A Command records an event only when some Subscriber matches it, so a case nobody listens to writes nothing and never tries to serialize its values.

## Case events

Every Command that has a Subscriber produces a **Case event** when it finishes, named after the class: `Enrollment::Approve` becomes `enrollment.approve`. Nothing to write in the command: the Subscriber says what it uses.

```ruby
class Enrollment::Approve < Lucid::Case::Command
  attributes :enrollment

  act do
    enrollment.update!(status: :approved)
    success(enrollment: enrollment, receipt_url: receipt_url)
  end
end

class Billing::OnEnrollmentApproved < Lucid::Case::Subscriber
  subscribe Enrollment::Approve
  attributes :enrollment

  act do
    Billing::StartInvoice.call(enrollment: enrollment)
    success
  end
end
```

The event of `Enrollment::Approve` carries `{ enrollment: <record> }` and nothing else: `receipt_url` stays in the result for the controller, and the `input` is not recorded. A success records an event with type `:ok`. A `failure(:card_declined)` records one with that type, written after the rollback of the case, and carries the keys the Subscribers of that outcome ask for. An exception records nothing: it is a bug, and goes to your error tracker. Queries and subscribers never record.

A Subscriber asks for a key the result does not have, and has no `default:`: the command raises `MissingEventPayload` where the event is recorded, so the test of the emitter fails with the subscriber, the key and what to declare.

### Sensitive keys

A key that matches the app's `filter_parameters` (`password`, `token`, `secret`...) cannot be asked for with `subscribe ClassName`: it raises `SensitivePayload`, with the way out. Ask for an id and load the data in the Subscriber, or let the emitter publish it on purpose with `emits` (below).

## Declaring a fact: `emits`

`emits` gives a name to a fact and sets its payload in the Command itself. It is for events that are not "this command finished", and for data that is sensitive on purpose.

```ruby
class User::Invite < Lucid::Case::Command
  emits :user_invited, on: :success, payload: %i[user reset_token]
  emits :invite_refused, on: :already_member, payload: ->(result) { { email: email } }
  emits :schema_provisioned, after: :provision_schema, payload: %i[organization]
end

class Account::OnUserInvited < Lucid::Case::Subscriber
  subscribe :user_invited
  attributes :user, :reset_token
end
```

- `on:` takes `:success`, `:failure`, `:any` or failure types, and publishes when the case ends with that outcome. `after:` takes a step and publishes when it ends with `continue` or `skip_to`, with the content accumulated until then. Exactly one of them is required.
- `payload:` is a list of keys of the result (or of the accumulated content), or a callable run in the case that receives the result. A listed key the result does not have raises `MissingEventPayload`. The payload is the emitter's declaration, so there is no `filter_parameters` check.
- The event is recorded only when something subscribes to its name. When the app loads, `Lucid::Case::Events.verify!` checks that the step of `after:` exists and that a payload given as a list carries every required attribute of the Subscribers (`InvalidSubscription`).

## Custom events

`emit` publishes a fact beyond the result of the command, from inside the body:

```ruby
class Payment::Charge < Lucid::Case::Command
  act do
    payment.capture!
    emit(:credit_limit_reached, customer_id: payment.customer_id, secret_note: "x") if payment.customer.at_limit?
    success(payment: payment)
  end
end
```

`emit(name, **data)` and `emits` look alike on purpose, as `validate` and `validates` do: `emits` declares the fact on the class for an outcome, `emit` publishes it now, for a fact that depends on a condition in the middle of the body. The payload of an `emit` is the keys the Subscribers ask for, taken from `data`: `secret_note` above is stored only if a Subscriber asks for it. `:credit_limit_reached` and `"credit_limit_reached"` are the same event. `emit` in a query or a subscriber raises `EmitOutsideCommand`.

## Subscribers

A subscriber is a case of kind `:subscriber`. It declares what it reacts to with `subscribe` and receives the event:

```ruby
class Billing::OnEnrollmentApproved < Lucid::Case::Subscriber
  subscribe Enrollment::Approve
  attributes :enrollment

  act do
    Billing::StartInvoice.call(enrollment: enrollment)
    success
  end
end
```

The `attributes` of a Subscriber (except `event`) are the payload it asks for. They are filled from `event.payload`, each one is required unless it has a `default:`, and one that the event does not carry raises `MissingEventPayload`: in the test of the emitter when it is recorded, or at delivery for an old event (the delivery is retried and the error reaches your tracker). A `validates` that fails in a Subscriber raises `InvalidEventPayload` instead of returning a `failure`, because a wrong payload is a bug, not a business outcome. `event` is still available (`event.payload`, `event.name`, `event.id`).

A subscriber is transactional like a command (`transaction :disabled` works), accepts `step`, `catch`, `finally` and hooks, and never produces events of its own: the commands it calls produce theirs. It can be called directly in a test with `Billing::OnEnrollmentApproved.call(event: event)`.

`subscribe` takes a command class (Case event) or a name (Custom event), and can appear several times:

```ruby
class Dashboard::OnEnrollmentChange < Lucid::Case::Subscriber
  subscribe Enrollment::Approve
  subscribe Enrollment::Reject, on: :any
  subscribe :credit_limit_reached
  subscribe Provisioning::Run, step: :start
end
```

`on:` says which outcome you want: `:success` (default), `:failure`, `:any`, a failure type such as `:card_declined`, or an array of them. It does not apply to custom events. `subscribe` outside a subscriber raises `SubscribeOutsideSubscriber`; an invalid target, step or `on:` raises `InvalidSubscription`.

`subscribe` is a public class method, so it also works from outside, which is useful when you keep the wiring in one place:

```ruby
Rails.application.config.to_prepare do
  Billing::OnEnrollmentApproved.subscribe(Enrollment::Approve)
end
```

For a small reaction that does not deserve a class, subscribe a block with a name:

```ruby
Lucid::Case.subscribe(Enrollment::Approve, as: :guardian_mailer, attributes: %i[enrollment]) do |event|
  GuardianMailer.approved(event.payload[:enrollment]).deliver_later
end
```

A block asks for its payload with `attributes:`, since it has no class to declare them in. `as:` is the identity of the subscriber and is required when deduplication is on or the subscription is `ordered`. Without it the gem derives an id from the file and line of the declaration, which is stable across processes and reloads; give an explicit `as:` if you move the code around while events are pending.

### Where subscribers load

Rails loads classes on demand in development and test. A subscriber nobody referenced yet would not be registered and the event would go out unnoticed. At boot, and on every reload, the gem clears the registry and loads the directories in `config.events.load_paths` (default `%w[app/models]`). A directory that does not exist raises `ArgumentError`. If your subscribers live elsewhere, point to them:

```ruby
config.events.load_paths = %w[app/subscribers]
```

## Steps

A subscriber can follow a step of a stepped command:

```ruby
subscribe Order::Place, step: :reserve_stock
```

The step event carries the keys the Subscribers ask for from the `continue`, `skip_to` or `success` that ended the step, and is only recorded when some subscriber asks for that step. To publish a fact after a step with an explicit payload, see `emits ... after:`.

The rule is that **the event follows the data**. In a transactional case, if a later step fails, the transaction rolls back, the reservation is gone, and so is the event. In a case with `transaction :disabled`, each step commits on its own:

```ruby
class Provisioning::Run < Lucid::Case::Command
  transaction :disabled
  step(:start) { provisioning.update!(status: :running); continue }
  step(:configure_dns) { Dns::Configure.call(host: provisioning.host); success }
end
```

If `configure_dns` raises, the status `running` stays in the database, and so does the event of `start`, which is delivered. That is where step events are worth the most: following long pipelines.

## The event

Subscribers receive a `Lucid::Case::Event`: `id` (a UUID), `kind` (`:case`, `:step` or `:custom`), `name`, `source` (the class that produced it), `step`, `type`, `success?`, `payload`, `context`, `occurred_at`, `to_h` and `Event.from_h`.

`payload` goes through `ActiveJob::Arguments`, like the arguments of a job: records become GlobalIDs and come back reloaded when the subscriber runs, so it sees the record as it is then, not a copy. Something that cannot be serialized (a lambda, a record that was not saved) raises `UnserializableEvent`, and only when a Subscriber asked for that key. In a transactional case that rolls everything back. In a case with `transaction :disabled` the data is already written, so the exception rises and, with logging on, a line says the event was lost.

## Delivery

With `config.events.store = :outbox` (the default) each event is a row in `lucid_case_events`, written in the command's transaction. After the commit a **relay** hands the row to the transport, which by default enqueues one `Lucid::Case::Events::DeliveryJob` per subscriber. A subscriber that fails is retried on its own, with a growing wait between attempts (`config.events.delivery_attempts` executions, default 5) and the others are untouched. A subscriber that returns a `failure` counts as delivered.

If the process dies between the commit and the relay, the row stays pending. Schedule a sweep that delivers what was left behind and purges old rows:

```ruby
Lucid::Case::Events.relay_pending
```

Run it every minute with cron or your job backend's recurring tasks. With solid_queue, first wrap it in a job:

```ruby
class RelayPendingEventsJob < ApplicationJob
  def perform
    Lucid::Case::Events.relay_pending
  end
end
```

and schedule it in `config/recurring.yml`:

```yaml
production:
  relay_pending_events:
    class: RelayPendingEventsJob
    schedule: every minute
```

With sidekiq-cron, schedule the same job with `"* * * * *"`. If nothing schedules the sweep, events whose relay was interrupted stay pending until someone runs it. It claims rows so two sweeps never take the same one, and raises `RelayFailed` with the ids after the whole batch when a transport failed, so the failure shows in your job backend.

`config.events.retention` (default `7.days`) says how long delivered rows are kept, and the sweep deletes older ones when `config.events.purge` is `:enabled`. Rows that were not delivered are never deleted. The outbox is not an audit trail: keep your own record if you need one.

With `store = :inline` there is no table: subscribers run in-process right after the commit. It is at-most-once, which is fine in tests and in apps that do not want the migration. If a subscriber raises, the others of that event still run and the first error is raised afterwards; the events recorded later in the same transaction are not delivered, because the commit callbacks stop at the first error. Use the outbox when events cannot be lost.

### Delivery is at least once

A subscriber can receive the same event twice, and events are not ordered. Make subscribers idempotent using `event.id`:

```ruby
class Billing::OnEnrollmentApproved < Lucid::Case::Subscriber
  subscribe Enrollment::Approve
  attributes :enrollment

  act do
    Invoice.find_or_create_by!(source_event_id: event.id) { |invoice| invoice.enrollment = enrollment }
    success
  end
end
```

Or let the gem skip repeated deliveries (the marks in `lucid_case_deliveries` are purged with the same retention): `config.events.deduplication = :enabled` (needs the `:outbox` store, raises `ArgumentError` with `:inline`) records `(event id, subscriber)` in `lucid_case_deliveries`. In a transactional subscriber the mark is inside its transaction, so the effect in the database happens once. In a block or a subscriber without transaction the mark is written before the call and removed if it raises, so the retry runs again.

### Order

Subscribe with `ordered: true` to receive the events of a subscription in the order they were recorded, one at a time:

```ruby
subscribe Ledger::Post, ordered: true
```

If the second event fails, the third waits until the second passes. That is what ordering costs, so it is off by default and per subscription. Order follows the id of the outbox row: two transactions that commit out of id order can be delivered in commit order, so do not use it to rebuild state that depends on a strict global sequence. A subscriber that starts being ordered begins at position 0 and replays the matching rows still in the table (up to `retention`). See "Ordered delivery" below.

Records that were destroyed before delivery cannot be reloaded: for a command that destroys its record, return the ids and ask for them. A delivery job drops an event whose records are gone (and logs it).

## Context

The subscriber runs in a job, without the request's `Current`. Capture what it needs when the event is recorded and restore it around each delivery:

```ruby
config.events.context = -> { { organization_id: Current.organization&.id } }
config.events.around_delivery = lambda do |context, &block|
  Current.set(organization_id: context[:organization_id], &block)
end
```

`context` must be a JSON friendly Hash (ids and strings, not records). The subscriber also sees it as `event.context`. With one schema per tenant, capture the schema in `context` and switch to it in `around_delivery`. The outbox then needs a table every tenant can see; `table_name` accepts a qualified name:

```ruby
config.events.table_name = "public.lucid_case_events"
```

## Observers

An observer is called where an event is born, synchronously: inside the transaction of a success, after the rollback of a failure (a typed `failure`, a `fail_if` guard or `validates`), and never for an exception. It runs whether or not any Subscriber exists, whatever the store, and receives an `ObservedEvent` with the complete `input` and `content` of the case, in process: nothing of it is serialized or stored. That makes observers the place for audit trails, metrics and structured logs of every case.

```ruby
Lucid::Case.configure do |config|
  config.events.observers << ->(event:, command:, result:) { AuditTrail.record(event, command, result) }
end
```

Use an observer when the record must exist if and only if the data does (an audit trail written in the same transaction). Use a subscriber to react later (jobs, emails). An observer that raises rolls back a transactional Command and propagates; in a `transaction :disabled` Command the error propagates without undoing what was written. The event an observer receives is not serialized: `input` and `content` hold the original objects.

## Logging

With logging on (see [Logging](logging.md)) each recorded event leaves a line. A case without a transaction that raises after recording events logs a `warn` listing the events that were kept and will be delivered. Failures that must not pass silently (a transport that failed, a delivery that gave up, an event already purged) log at `error`. Without logging the gem writes nothing, but `relay_pending` raises `RelayFailed` and a delivery job lets its last exception rise, so your job backend records it.

## Ordered delivery

An ordered subscription is delivered by `Lucid::Case::Events::OrderedDeliveryJob`, one per subscriber. It locks a cursor row (`lucid_case_cursors`) so only one job processes that subscriber at a time, takes the pending events of the subscription after the cursor, in recording order, and advances the cursor after each success. The first error stops the run and the job retries from the same event. The purge keeps events that an ordered subscriber has not processed yet.

## Transports

The transport is what the relay hands events to. See [Event transports](event-transports.md) to publish to SQS, RabbitMQ or anything else.
