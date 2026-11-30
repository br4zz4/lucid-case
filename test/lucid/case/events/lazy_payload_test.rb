require "test_helper"

class LazyPayloadProbe < User
  self.table_name = "users"

  class << self
    attr_accessor :locations

    def find(*)
      locations << Thread.current[:in_around] if locations
      super
    end
  end
end

class EventsLazyPayloadTest < OutboxTest
  def teardown
    LazyPayloadProbe.locations = nil
    Thread.current[:in_around] = nil
  ensure
    super
  end

  def recorded_row(payload)
    hold_events
    target = build_command("Enrollment::Approve") do
      logging :disabled
      attributes :enrollment
      act { success(enrollment: enrollment) }
    end
    Lucid::Case.subscribe(target, as: :lazy, attributes: [:enrollment]) { |_event| nil }
    target.call(enrollment: payload)
    record_class.order(:id).last
  end

  def test_to_event_does_not_deserialize_until_payload_is_read
    # arrange
    row = recorded_row(User.create!(name: "Ada"))
    calls = 0
    original = ActiveJob::Arguments.method(:deserialize)
    counter = lambda do |arguments|
      calls += 1
      original.call(arguments)
    end

    # act
    event = nil
    ActiveJob::Arguments.stub(:deserialize, counter) do
      event = row.to_event
      @before_read = calls
      event.payload
      event.payload
    end

    # assert
    assert_equal 0, @before_read
    assert_equal 1, calls
  end

  def test_records_are_located_on_first_read_not_on_to_event
    # arrange
    probe = LazyPayloadProbe.create!(name: "Grace")
    row = recorded_row(probe)
    LazyPayloadProbe.locations = []

    # act
    event = row.to_event
    located_before_read = LazyPayloadProbe.locations.size
    payload = event.payload

    # assert
    assert_equal 0, located_before_read
    assert_equal 1, LazyPayloadProbe.locations.size
    assert_equal probe.id, payload[:enrollment].id
  end

  def test_lazy_payload_equals_the_recorded_one
    # arrange
    user = User.create!(name: "Ada")
    row = recorded_row(user)

    # act
    event = row.to_event

    # assert
    assert_equal({ enrollment: user }, event.payload)
    assert_equal user, event.payload[:enrollment]
    assert_equal event.payload.keys, [:enrollment]
    assert_equal row.to_event, event
    assert_equal user.to_global_id.to_s, event.to_h[:payload]["enrollment"]["_aj_globalid"]
    assert_equal event, Lucid::Case::Event.from_h(event.to_h)
  end

  def test_delivery_locates_records_inside_around_delivery
    # arrange
    Lucid::Case.configuration.events.transport = :active_job
    Lucid::Case.configuration.events.around_delivery = lambda do |_context, &block|
      Thread.current[:in_around] = true
      block.call
    ensure
      Thread.current[:in_around] = false
    end
    probe = LazyPayloadProbe.create!(name: "Linus")
    target = approve_command
    received = []
    Lucid::Case.subscribe(target, as: :inside, attributes: [:enrollment]) { |event| received << event.payload[:enrollment] }
    LazyPayloadProbe.locations = []

    # act
    perform_inline { target.call(enrollment: probe) }

    # assert
    assert_equal [probe.id], received.map(&:id)
    assert_equal [nil, true], LazyPayloadProbe.locations
  end

  def test_relay_with_active_job_transport_does_not_touch_the_payload
    # arrange
    probe = LazyPayloadProbe.create!(name: "Ken")
    row = recorded_row(probe)
    Lucid::Case.configuration.events.transport = :active_job
    LazyPayloadProbe.locations = []
    calls = 0
    original = ActiveJob::Arguments.method(:deserialize)
    counter = lambda do |arguments|
      calls += 1
      original.call(arguments)
    end

    # act
    ActiveJob::Arguments.stub(:deserialize, counter) do
      Lucid::Case::Events::Relay.relay([row.uuid])
    end

    # assert
    assert_equal [row.uuid], delivery_arguments.map(&:first)
    assert_empty LazyPayloadProbe.locations
    assert_equal 0, calls
  end
end
