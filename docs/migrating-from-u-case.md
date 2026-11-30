# Migrating from u-case

The method names are close, so most of the work is mechanical.

| u-case | Lucid::Case |
|---|---|
| `class X < Micro::Case` that writes | `class X < Lucid::Case::Command` |
| `class X < Micro::Case` that only computes | `class X < Lucid::Case::Query` |
| `attribute :a, default: 1` | `attributes :a, default: 1` (or `attribute :a, default: 1`) |
| `Success(result: { a: 1 })` | `success(a: 1)` |
| `Failure(:type, result: { a: 1 })` | `failure(:type, a: 1)` |
| `Failure(result: { a: 1 })` | `failure(a: 1)`, type `:error` |
| `transaction do ... end` in `call!` | gone, commands are transactional |
| `def call!` | `act do ... end` |
| `rescue X => e; Failure(...)` | `catch(X) { \|ctx\| failure(:type, error: ctx.error) }` |
| `perform_later` inside `call!` (u-case) | `after_commit { \|result\| ... }` |
| `Micro::Case::Result` in specs | `Lucid::Case::Result` |
| hand-rolled caching | `Query` with `cache duration:` |

`attributes`, `validates :params, kind: Hash`, `result[:a]`, `result.type`, `result.success?`, `result.data`, `on_success` and `on_failure(:type)` stay as they are, so controllers keep working.

## Order of work

Replace the superclass with `Command` or `Query`. Rewrite `Success` and `Failure` as lowercase `success` and `failure`, which take keywords instead of `result:`. Delete manual `transaction do` blocks, and add `transaction :disabled` where a transaction is wrong: external I/O, batches, a case that saves its own failure. Turn the `rescue` blocks that end in a failure into `catch`. Move `perform_later` and notifications into `after_commit` so they only fire after a successful commit. If a query raises `ActiveRecord::ReadOnlyError` in your tests, it writes, so make it a command.

## What behaves differently

Commands roll back on `failure`, not only on exceptions. `after_commit` hooks run after the outermost transaction commits, where code in u-case's `call!` used to run before it. `success` and `failure` are private instance methods. An `act` that returns something that is not a result raises `UnexpectedResult`.

## Before and after

```ruby
class Student::Create < Micro::Case
  attributes :params
  validates :params, kind: Hash

  def call!
    ActiveRecord::Base.transaction do
      student = Student.new(params)
      if student.save
        StudentMailer.welcome(student).deliver_later
        Success(result: { student: student })
      else
        Failure(:invalid, result: { errors: student.errors })
      end
    end
  rescue ActiveRecord::RecordNotUnique => e
    Failure(:duplicated, result: { error: e })
  end
end
```

```ruby
class Student::Create < Lucid::Case::Command
  attributes :params
  validates :params, kind: Hash

  after_commit { |result| StudentMailer.welcome(result[:student]).deliver_later }

  act do
    student = Student.new(params)
    next failure(:invalid, errors: student.errors) unless student.save

    success(student: student)
  end

  catch(ActiveRecord::RecordNotUnique) { |ctx| failure(:duplicated, error: ctx.error) }
end
```

## From `call!` to `act`

Lucid::Case 0.x declared the body with `def call!`. It was deprecated in 0.5.0 and removed in 1.0.0: a case without `act` or steps now raises `NotImplementedError` ("must declare act or steps"), and a leftover `def call!` is just an unused method. Declare the body with `act` instead, the same way you declare `step`. The swap is mechanical: `act` runs as a method of the case, so attributes, private methods and an early `return` work as they did in `call!`. There is no `super` to call.

Before (0.x):

```ruby
class Orders::Charge < Lucid::Case::Command
  attributes :order

  def call!
    Gateway.charge(order)
    success(order: order)
  end
end
```

After:

```ruby
class Orders::Charge < Lucid::Case::Command
  attributes :order

  act do
    Gateway.charge(order)
    success(order: order)
  end
end
```

To migrate without a big bang, stay on the `v0.5.0` tag: it still runs `call!` and warns once per class through `Lucid::Case.deprecator` (`Rails.application.deprecators[:lucid_case]`). Clear the warnings, then move to 1.0.0.
