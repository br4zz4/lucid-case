require "test_helper"

class EventsEmitsTest < OutboxTest
  def setup
    super
    Lucid::Case::Events::Emitting.clear!
  end

  def teardown
    Lucid::Case::Events::Emitting.clear!
  ensure
    super
  end

  def stored_payload
    record_class.sole.to_event.payload
  end

  def subscribe_to(event_name, *keys, id: "Listener::On#{event_name.to_s.camelize}")
    build_subscriber(id) do
      subscribe event_name
      attributes(*keys)
    end
  end

  def test_emits_on_success_records_the_named_event_with_the_listed_keys
    # arrange
    command = build_command("Organization::Create") do
      emits :organization_created, on: :success, payload: %i[resource]
      act { success(resource: 7, other: 8) }
    end
    subscribe_to(:organization_created, :resource)

    # act
    command.call

    # assert
    row = record_class.sole
    assert_equal "organization_created", row.name
    assert_equal "custom", row.kind
    assert_equal "Organization::Create", row.source
    assert_equal({ resource: 7 }, stored_payload)
  end

  def test_emits_is_not_recorded_without_subscriber
    # arrange
    command = build_command("Organization::Create") do
      emits :organization_created, on: :success, payload: %i[resource]
      act { success(resource: 7) }
    end

    # act
    command.call

    # assert
    assert_equal 0, record_class.count
  end

  def test_emits_with_callable_payload_runs_in_the_case_and_receives_the_result
    # arrange
    command = build_command("Organization::Create") do
      attributes :tenant
      emits :organization_created, on: :success, payload: ->(result) { { tenant: tenant, resource: result[:resource] } }
      act { success(resource: 7) }
    end
    subscribe_to(:organization_created, :tenant, :resource)

    # act
    command.call(tenant: "alfa")

    # assert
    assert_equal({ tenant: "alfa", resource: 7 }, stored_payload)
  end

  def test_emits_on_failure_type_only_fires_for_that_type
    # arrange
    command = build_command("Enrollment::Approve") do
      attributes :outcome
      emits :enrollment_refused, on: :class_full, payload: %i[errors]
      act { outcome == :full ? failure(:class_full, errors: ["full"]) : failure(:other, errors: ["x"]) }
    end
    subscribe_to(:enrollment_refused, :errors)

    # act
    command.call(outcome: :other)
    command.call(outcome: :full)

    # assert
    assert_equal({ errors: ["full"] }, stored_payload)
  end

  def test_emits_on_failure_fires_for_any_failure_but_not_for_success
    # arrange
    command = build_command("Enrollment::Approve") do
      attributes :ok
      emits :enrollment_failed, on: :failure, payload: %i[errors]
      act { ok ? success(errors: []) : failure(:boom, errors: ["b"]) }
    end
    subscribe_to(:enrollment_failed, :errors)

    # act
    command.call(ok: true)
    command.call(ok: false)

    # assert
    assert_equal({ errors: ["b"] }, stored_payload)
  end

  def test_emits_on_any_fires_for_success_and_failure
    # arrange
    command = build_command("Enrollment::Approve") do
      attributes :ok
      emits :enrollment_done, on: :any, payload: %i[value]
      act { ok ? success(value: 1) : failure(:boom, value: 2) }
    end
    subscribe_to(:enrollment_done, :value)

    # act
    command.call(ok: true)
    command.call(ok: false)

    # assert
    assert_equal [1, 2], record_class.order(:id).map { |row| row.to_event.payload[:value] }
  end

  def test_emits_missing_list_key_raises_missing_event_payload
    # arrange
    command = build_command("Organization::Create") do
      emits :organization_created, on: :success, payload: %i[resource]
      act { success(other: 1) }
    end
    subscribe_to(:organization_created, :resource)

    # act
    error = assert_raises(Error::MissingEventPayload) { command.call }

    # assert
    assert_includes error.message, ":resource"
    assert_includes error.message, "Organization::Create"
  end

  def test_emits_after_step_is_undone_with_the_transaction
    # arrange
    command = build_command("Organization::Create") do
      emits :schema_provisioned, after: :provision_schema, payload: %i[schema]
      step(:provision_schema) { continue(schema: "alfa") }
      step(:finish) { failure(:boom) }
    end
    subscribe_to(:schema_provisioned, :schema)

    # act
    command.call

    # assert
    assert_equal 0, record_class.count
  end

  def test_emits_after_step_stays_recorded_without_transaction
    # arrange
    command = build_command("Organization::Create") do
      transaction :disabled
      emits :schema_provisioned, after: :provision_schema, payload: %i[schema]
      step(:provision_schema) { continue(schema: "alfa") }
      step(:finish) { failure(:boom) }
    end
    subscribe_to(:schema_provisioned, :schema)

    # act
    command.call

    # assert
    assert_equal "schema_provisioned", record_class.sole.name
    assert_equal({ schema: "alfa" }, stored_payload)
  end

  def test_emits_after_step_takes_keys_from_the_accumulated_content
    # arrange
    command = build_command("Organization::Create") do
      emits :schema_provisioned, after: :provision_schema, payload: %i[organization schema]
      step(:build) { continue(organization: 3) }
      step(:provision_schema) { continue(schema: "alfa") }
      step(:finish) { success }
    end
    subscribe_to(:schema_provisioned, :organization, :schema)

    # act
    command.call

    # assert
    assert_equal({ organization: 3, schema: "alfa" }, stored_payload)
  end

  def test_emits_without_on_or_after_raises_argument_error
    # arrange
    # act
    error = assert_raises(ArgumentError) { build_command("Organization::Create") { emits :organization_created, payload: %i[a] } }

    # assert
    assert_includes error.message, "on: or after:"
  end

  def test_emits_with_on_and_after_raises_argument_error
    # arrange
    # act
    error = assert_raises(ArgumentError) do
      build_command("Organization::Create") { emits :organization_created, on: :success, after: :build, payload: %i[a] }
    end

    # assert
    assert_includes error.message, "on: or after:"
  end

  def test_emits_in_query_raises_side_effect_in_query
    # arrange
    # act
    # assert
    assert_raises(Error::SideEffectInQuery) do
      build_case("Report::Build", parent: Lucid::Case::Query) { emits :built, on: :success, payload: %i[a] }
    end
  end

  def test_verify_raises_for_an_unknown_step
    # arrange
    build_command("Organization::Create") do
      emits :schema_provisioned, after: :missing_step, payload: %i[schema]
      step(:provision_schema) { success }
    end

    # act
    error = assert_raises(Error::InvalidSubscription) { Lucid::Case::Events.verify! }

    # assert
    assert_includes error.message, "missing_step"
    assert_includes error.message, "Organization::Create"
  end

  def test_verify_raises_when_the_list_lacks_a_key_a_subscriber_requires
    # arrange
    build_command("Organization::Create") { emits :x, on: :success, payload: %i[a] }
    subscribe_to(:x, :b, id: "Listener::OnX")

    # act
    error = assert_raises(Error::InvalidSubscription) { Lucid::Case::Events.verify! }

    # assert
    assert_includes error.message, ":b"
    assert_includes error.message, "[:a]"
    assert_includes error.message, "Listener::OnX"
  end

  def test_verify_passes_with_a_matching_list_a_default_and_a_callable
    # arrange
    build_command("Organization::Create") { emits :x, on: :success, payload: %i[a] }
    build_command("Organization::Update") { emits :y, on: :success, payload: ->(_result) { {} } }
    build_subscriber("Listener::OnX") do
      subscribe :x
      attributes :a
      attribute :b, default: nil
    end
    subscribe_to(:y, :anything, id: "Listener::OnY")

    # act
    # assert
    Lucid::Case::Events.verify!
  end

  def test_emit_records_only_what_the_subscriber_asks_for
    # arrange
    command = build_command("Payment::Charge") do
      act do
        emit(:limit_reached, customer_id: 1, secret_note: "x")
        success
      end
    end
    subscribe_to(:limit_reached, :customer_id)

    # act
    command.call

    # assert
    assert_equal({ customer_id: 1 }, stored_payload)
  end

  def test_emit_without_subscriber_records_nothing
    # arrange
    command = build_command("Payment::Charge") do
      act do
        emit(:limit_reached, customer_id: 1)
        success
      end
    end

    # act
    command.call

    # assert
    assert_equal 0, record_class.count
  end

  def test_emit_missing_requested_key_raises
    # arrange
    command = build_command("Payment::Charge") do
      act do
        emit(:limit_reached, other: 1)
        success
      end
    end
    subscribe_to(:limit_reached, :customer_id)

    # act
    error = assert_raises(Error::MissingEventPayload) { command.call }

    # assert
    assert_includes error.message, ":customer_id"
    assert_includes error.message, "[:other]"
  end
end
