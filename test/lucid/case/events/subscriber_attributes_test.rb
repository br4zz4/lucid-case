require "test_helper"

class EventsSubscriberAttributesInlineTest < EventsTest
  def build_event(**overrides)
    Lucid::Case::Event.new(
      **{ id: "e1", kind: :case, name: "organization.create", source: "Organization::Create", type: :ok, occurred_at: Time.now }.merge(overrides)
    )
  end

  def test_attributes_are_filled_from_the_payload_on_inline_delivery
    # arrange
    received = []
    command = build_command("Organization::Create") { act { success(resource: Order.create!(status: "new"), extra: 5, hidden: 1) } }
    build_subscriber("Provisioning::OnCreated") do
      subscribe command
      attributes :resource, :extra
      act do
        received << [resource, extra, event.payload]
        success
      end
    end

    # act
    command.call

    # assert
    resource, extra, payload = received.sole
    assert_equal Order.last, resource
    assert_equal 5, extra
    assert_equal %i[extra resource], payload.keys.sort
  end

  def test_each_subscriber_receives_only_its_own_attributes
    # arrange
    seen = {}
    command = build_command("Organization::Create") { act { success(resource: 1, extra: 2) } }
    build_subscriber("Provisioning::OnCreated") do
      subscribe command
      attributes :resource
      act do
        seen[:provisioning] = attribute_values.except(:event)
        success
      end
    end
    build_subscriber("Mailer::OnCreated") do
      subscribe command
      attributes :extra
      act do
        seen[:mailer] = attribute_values.except(:event)
        success
      end
    end

    # act
    command.call

    # assert
    assert_equal({ provisioning: { resource: 1 }, mailer: { extra: 2 } }, seen)
  end

  def test_direct_call_with_event_fills_the_attributes
    # arrange
    subscriber = build_subscriber("Provisioning::OnCreated") do
      attributes :resource
      act { success(seen: resource) }
    end
    event = build_event(payload: { resource: 42 })

    # act
    result = subscriber.call(event: event)

    # assert
    assert result.success?
    assert_equal 42, result[:seen]
  end

  def test_event_payload_is_available_in_the_subscriber
    # arrange
    subscriber = build_subscriber("Provisioning::OnCreated") do
      attributes :resource
      act { success(payload: event.payload) }
    end
    event = build_event(payload: { resource: 42, other: 1 })

    # act
    result = subscriber.call(event: event)

    # assert
    assert_equal({ resource: 42, other: 1 }, result[:payload])
  end

  def test_explicit_input_wins_over_the_payload
    # arrange
    subscriber = build_subscriber("Provisioning::OnCreated") do
      attributes :resource
      act { success(seen: resource) }
    end

    # act
    result = subscriber.call(event: build_event(payload: { resource: 1 }), resource: 2)

    # assert
    assert_equal 2, result[:seen]
  end

  def test_missing_attribute_raises_missing_event_payload
    # arrange
    subscriber = build_subscriber("Provisioning::OnCreated") do
      attributes :resource
      act { success }
    end

    # act
    error = assert_raises(Error::MissingEventPayload) { subscriber.call(event: build_event(payload: { other: 1 })) }

    # assert
    assert_includes error.message, "Provisioning::OnCreated"
    assert_includes error.message, ":resource"
    assert_includes error.message, "[:other]"
  end

  def test_default_makes_the_attribute_optional_in_the_subscriber
    # arrange
    subscriber = build_subscriber("Provisioning::OnCreated") do
      attributes :resource
      attribute :note, default: "none"
      act { success(note: note) }
    end

    # act
    result = subscriber.call(event: build_event(payload: { resource: 1 }))

    # assert
    assert_equal "none", result[:note]
  end

  def test_failing_validates_raises_invalid_event_payload
    # arrange
    subscriber = build_subscriber("Provisioning::OnCreated") do
      attributes :resource
      validates :resource, presence: true
      act { success }
    end

    # act
    error = assert_raises(Error::InvalidEventPayload) { subscriber.call(event: build_event(payload: { resource: nil })) }

    # assert
    assert_includes error.message, "Provisioning::OnCreated"
  end

  def test_failing_validates_on_inline_delivery_raises_instead_of_failure
    # arrange
    command = build_command("Organization::Create") { act { success(resource: nil) } }
    build_subscriber("Provisioning::OnCreated") do
      subscribe command
      attributes :resource
      validates :resource, presence: true
      act { success }
    end

    # act
    # assert
    assert_raises(Error::InvalidEventPayload) { command.call }
  end
end

class EventsSubscriberAttributesOutboxTest < OutboxTest
  def setup
    super
    hold_events
  end

  def job
    Lucid::Case::Events::DeliveryJob
  end

  def delivery_jobs
    enqueued_jobs.select { |item| item["job_class"] == job.name }
  end

  def test_delivery_job_fills_the_attributes_from_the_outbox_row
    # arrange
    received = []
    command = build_command("Organization::Create") { act { success(resource: Order.create!(status: "new"), extra: 5, hidden: 1) } }
    build_subscriber("Provisioning::OnCreated") do
      subscribe command
      attributes :resource, :extra
      act do
        received << [resource, extra, event.payload.keys.sort]
        success
      end
    end
    command.call
    row = record_class.sole

    # act
    job.perform_now(row.uuid, "Provisioning::OnCreated")

    # assert
    resource, extra, keys = received.sole
    assert_equal Order.last, resource
    refute_same Order.last, resource
    assert_equal 5, extra
    assert_equal %i[extra resource], keys
  end

  def test_missing_attribute_in_the_row_raises_and_the_delivery_is_retried
    # arrange
    command = build_command("Organization::Create") { act { success(resource: 1) } }
    build_subscriber("Provisioning::OnCreated") do
      subscribe command
      attributes :resource
      act { success }
    end
    command.call
    row = record_class.sole
    row.update_columns(payload: {})
    clear_enqueued_jobs

    # act
    job.perform_now(row.uuid, "Provisioning::OnCreated")

    # assert
    assert_equal 1, delivery_jobs.size
    assert_equal [row.uuid, "Provisioning::OnCreated"], ActiveJob::Arguments.deserialize(delivery_jobs.first["arguments"])
  end

  def test_missing_attribute_gives_up_with_missing_event_payload_after_the_attempts
    # arrange
    Lucid::Case.configuration.events.delivery_attempts = 1
    command = build_command("Organization::Create") { act { success(resource: 1) } }
    build_subscriber("Provisioning::OnCreated") do
      subscribe command
      attributes :resource
      act { success }
    end
    command.call
    row = record_class.sole
    row.update_columns(payload: {})

    # act
    # assert
    assert_raises(Error::MissingEventPayload) { job.perform_now(row.uuid, "Provisioning::OnCreated") }
  end

  def test_failing_validates_in_the_delivery_raises_invalid_event_payload
    # arrange
    Lucid::Case.configuration.events.delivery_attempts = 1
    command = build_command("Organization::Create") { act { success(resource: nil) } }
    build_subscriber("Provisioning::OnCreated") do
      subscribe command
      attributes :resource
      validates :resource, presence: true
      act { success }
    end
    command.call
    row = record_class.sole

    # act
    # assert
    assert_raises(Error::InvalidEventPayload) { job.perform_now(row.uuid, "Provisioning::OnCreated") }
  end
end
