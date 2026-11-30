require "test_helper"

class EventsPullPayloadTest < OutboxTest
  def organization_create(name = "Organization::Create", &block)
    build_command(name) do
      attributes :params
      act { success(resource: Order.create!(status: "new"), set_password_url: "https://x/secret", extra: 1) }
      class_eval(&block) if block
    end
  end

  def stored_payload
    record_class.sole.to_event.payload
  end

  def test_nothing_is_recorded_without_subscriber
    # arrange
    command = organization_create

    # act
    command.call(params: { name: "Alfa" })

    # assert
    assert_equal 0, record_class.count
  end

  def test_observers_are_called_without_subscriber
    # arrange
    command = organization_create
    calls = []
    Lucid::Case.configuration.events.observers << ->(event:, command:, result:) { calls << event }

    # act
    command.call(params: { name: "Alfa" })

    # assert
    assert_equal 0, record_class.count
    assert_equal 1, calls.size
    assert_equal({ name: "Alfa" }, calls.first.input[:params])
    assert_equal %i[resource set_password_url extra], calls.first.content.keys
  end

  def test_payload_is_the_union_of_the_attributes_of_the_subscribers
    # arrange
    command = organization_create
    build_subscriber("Provisioning::OnCreated") do
      subscribe command
      attributes :resource
    end
    build_subscriber("Mailer::OnCreated") do
      subscribe command
      attributes :resource, :extra
    end

    # act
    command.call(params: { name: "Alfa", password: "123456" })

    # assert
    assert_equal %i[extra resource], stored_payload.keys.sort
    assert_equal 1, stored_payload[:extra]
    refute_includes record_class.sole.payload.to_s, "123456"
    refute_includes record_class.sole.payload.to_s, "secret"
  end

  def test_input_is_never_in_the_payload
    # arrange
    command = organization_create
    build_subscriber("Provisioning::OnCreated") do
      subscribe command
      attributes :params
    end

    # act
    error = assert_raises(Error::MissingEventPayload) { command.call(params: { name: "Alfa" }) }

    # assert
    assert_match(/:params/, error.message)
    assert_equal 0, record_class.count
  end

  def test_block_subscriber_with_attributes_takes_only_those_keys
    # arrange
    command = organization_create
    Lucid::Case.subscribe(command, as: :block_listener, attributes: [:extra]) { |event| event }

    # act
    command.call(params: {})

    # assert
    assert_equal({ extra: 1 }, stored_payload)
  end

  def test_block_subscriber_without_attributes_gets_empty_payload
    # arrange
    command = organization_create
    Lucid::Case.subscribe(command, as: :block_listener) { |event| event }

    # act
    command.call(params: {})

    # assert
    assert_equal({}, stored_payload)
  end

  def test_payload_depends_on_the_outcome
    # arrange
    command = build_command("Enrollment::Approve") do
      attributes :enrollment
      act { failure(:class_full, errors: ["full"], hidden: 1) }
    end
    build_subscriber("Billing::OnApproved") do
      subscribe command
      attributes :enrollment
    end
    build_subscriber("Waitlist::OnClassFull") do
      subscribe command, on: :class_full
      attributes :errors
    end

    # act
    command.call(enrollment: 1)

    # assert
    assert_equal({ errors: ["full"] }, stored_payload)
    assert_equal "class_full", record_class.sole.result_type
  end

  def test_only_subscribers_of_the_outcome_are_delivered
    # arrange
    with_events(store: :inline)
    delivered = []
    command = build_command("Enrollment::Approve") do
      act { failure(:class_full, errors: ["full"]) }
    end
    Lucid::Case.subscribe(command, as: :on_success, attributes: [:enrollment]) { |event| delivered << :on_success }
    Lucid::Case.subscribe(command, as: :on_full, on: :class_full, attributes: [:errors]) { |event| delivered << [:on_full, event.payload] }

    # act
    command.call

    # assert
    assert_equal [[:on_full, { errors: ["full"] }]], delivered
  end

  def test_missing_attribute_raises_at_recording_naming_subscriber_key_and_returned_keys
    # arrange
    command = build_command("Organization::Create") do
      act { success(resource: 1) }
    end
    build_subscriber("Provisioning::OnCreated") do
      subscribe command
      attributes :organization
    end

    # act
    error = assert_raises(Error::MissingEventPayload) { command.call }

    # assert
    assert_includes error.message, "Provisioning::OnCreated"
    assert_includes error.message, ":organization"
    assert_includes error.message, "[:resource]"
    assert_equal 0, record_class.count
  end

  def test_subscribe_class_name_rejects_a_sensitive_key
    # arrange
    Lucid::Case.configuration.filter_parameters = [:password]
    command = build_command("Organization::Create") do
      act { success(set_password_url: "https://x/secret") }
    end
    build_subscriber("Provisioning::OnCreated") do
      subscribe command
      attributes :set_password_url
    end

    # act
    error = assert_raises(Error::SensitivePayload) { command.call }

    # assert
    assert_includes error.message, "Provisioning::OnCreated"
    assert_includes error.message, ":set_password_url"
    assert_includes error.message, "filter_parameters"
    assert_includes error.message, "emits"
    assert_equal 0, record_class.count
  end

  def test_sensitive_key_is_rejected_for_a_step_subscription
    # arrange
    Lucid::Case.configuration.filter_parameters = [:password]
    command = build_command("Organization::Create") do
      step(:invite) { continue(set_password_url: "https://x/secret") }
      step(:done) { success }
    end
    build_subscriber("Provisioning::OnInvited") do
      subscribe command, step: :invite
      attributes :set_password_url
    end

    # act
    # assert
    assert_raises(Error::SensitivePayload) { command.call }
  end

  def test_emit_does_not_check_sensitive_keys
    # arrange
    Lucid::Case.configuration.filter_parameters = [:password]
    command = build_command("Organization::Create") do
      act do
        emit(:invited, password_hint: "x")
        success
      end
    end
    build_subscriber("Mailer::OnInvited") do
      subscribe :invited
      attributes :password_hint
    end

    # act
    command.call

    # assert
    assert_equal({ password_hint: "x" }, stored_payload)
  end

  def test_emits_does_not_check_sensitive_keys
    # arrange
    Lucid::Case.configuration.filter_parameters = [:password]
    command = build_command("Organization::Create") do
      emits :invited, on: :success, payload: %i[set_password_url]
      act { success(set_password_url: "https://x/secret") }
    end
    build_subscriber("Mailer::OnInvited") do
      subscribe :invited
      attributes :set_password_url
    end

    # act
    command.call

    # assert
    assert_equal({ set_password_url: "https://x/secret" }, stored_payload)
    assert_equal "invited", record_class.sole.name
  end

  def test_default_makes_the_attribute_optional
    # arrange
    command = build_command("Organization::Create") do
      act { success(resource: 1) }
    end
    build_subscriber("Provisioning::OnCreated") do
      subscribe command
      attributes :resource
      attribute :note, default: "none"
    end

    # act
    command.call

    # assert
    assert_equal({ resource: 1 }, stored_payload)
  end

  def test_record_is_stored_as_global_id_and_comes_back_reloaded
    # arrange
    command = organization_create
    build_subscriber("Provisioning::OnCreated") do
      subscribe command
      attributes :resource
    end

    # act
    command.call(params: {})

    # assert
    assert_equal({ "_aj_globalid" => Order.last.to_global_id.to_s }, record_class.sole.payload["resource"])
    assert_equal Order.last, stored_payload[:resource]
    refute_same Order.last, stored_payload[:resource]
  end
end
