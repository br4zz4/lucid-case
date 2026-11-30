require "test_helper"

class ActTest < EventsTest
  Error = Lucid::Case::Error

  def test_act_in_command_returns_success_with_content
    # arrange
    klass = build_command("Users::Create") do
      attributes :params
      act { success(user: User.create!(params)) }
    end

    # act
    result = klass.call(params: { name: "Ana" })

    # assert
    assert result.success?
    assert_equal "Ana", result[:user].name
  end

  def test_act_in_command_runs_inside_transaction
    # arrange
    seen = []
    klass = build_command("Users::Create") do
      act do
        seen << User.connection.transaction_open?
        success
      end
    end

    # act
    klass.call

    # assert
    assert_equal [true], seen
  end

  def test_act_in_command_rolls_back_on_exception
    # arrange
    klass = build_command("Users::Create") do
      act do
        User.create!(name: "Ana")
        raise "boom"
      end
    end

    # act
    assert_raises(RuntimeError) { klass.call }

    # assert
    assert_equal 0, User.count
  end

  def test_act_in_command_runs_hooks
    # arrange
    log = []
    klass = build_command("Users::Create") do
      after_success { log << [:success, User.connection.transaction_open?] }
      after_commit { log << [:commit, User.connection.transaction_open?] }
      act do
        log << [:act, User.connection.transaction_open?]
        success
      end
    end

    # act
    klass.call

    # assert
    assert_equal [[:act, true], [:success, true], [:commit, false]], log
  end

  def test_act_in_command_records_case_event
    # arrange
    klass = build_command("Users::Create") { act { success(id: 1) } }
    spy(klass)

    # act
    klass.call

    # assert
    assert_equal [:case], events.map(&:kind)
    assert_equal :ok, events.first.type
    assert_equal({ id: 1 }, events.first.content)
  end

  def test_act_in_query_returns_success
    # arrange
    klass = build_case("Dashboard::Totals", parent: Lucid::Case::Query) { act { success(total: 1) } }

    # act
    result = klass.call

    # assert
    assert result.success?
    assert_equal 1, result[:total]
  end

  def test_act_in_query_prevents_writes
    # arrange
    klass = build_case("Dashboard::Totals", parent: Lucid::Case::Query) do
      act { success(user: User.create!(name: "Ana")) }
    end

    # act / assert
    assert_raises(ActiveRecord::ReadOnlyError) { klass.call }
  end

  def test_act_in_query_is_cached_when_cache_enabled
    # arrange
    config = Lucid::Case.configuration
    config.perform_caching = true
    config.cache_scope = :global
    config.cache_store = ActiveSupport::Cache::MemoryStore.new
    runs = []
    klass = build_case("Dashboard::Totals", parent: Lucid::Case::Query) do
      cache :enabled
      act do
        runs << :act
        success(total: 1)
      end
    end

    # act
    klass.call
    klass.call

    # assert
    assert_equal [:act], runs
  end

  def test_act_in_subscriber
    # arrange
    seen = nil
    klass = build_subscriber("Billing::OnApproved") do
      act do
        seen = event
        success
      end
    end
    event = Lucid::Case::Event.new(
      id: "e1", kind: :case, name: "enrollment.approve", source: "Enrollment::Approve", type: :ok, occurred_at: Time.now
    )

    # act
    result = klass.call(event: event)

    # assert
    assert result.success?
    assert_same event, seen
  end

  def test_block_runs_in_the_case_with_attributes_and_private_methods
    # arrange
    klass = build_command("Users::Create") do
      attributes :params
      act { success(name: params[:name], helper: helper_privado, klass: self.class) }

      private

      def helper_privado = :secret
    end

    # act
    result = klass.call(params: { name: "Ana" })

    # assert
    assert_equal "Ana", result[:name]
    assert_equal :secret, result[:helper]
    assert_same klass, result[:klass]
  end

  def test_act_does_not_log_steps_nor_record_step_events
    # arrange
    klass = build_command("Users::Create") do
      logging :enabled
      act { success }
    end
    spy(klass)

    # act
    klass.call

    # assert
    assert_equal [:case], events.map(&:kind)
    assert_empty log.string.lines.grep(/ step /)
    assert_includes log.string, "[Lucid::Case] Users::Create called"
    assert_includes log.string, "[Lucid::Case] Users::Create success"
  end

  def test_validations_run_before_act
    # arrange
    runs = []
    klass = build_command("Users::Create") do
      attributes :params
      validates :params, presence: true
      act do
        runs << :act
        success
      end
    end

    # act
    result = klass.call(params: nil)

    # assert
    assert result.failure?
    assert_equal :invalid_attributes, result.type
    assert_empty runs
  end

  def test_guards_run_before_act
    # arrange
    runs = []
    klass = build_command("Users::Create") do
      fail_if :blocked?
      act do
        runs << :act
        success
      end

      private

      def blocked? = true
    end

    # act
    result = klass.call

    # assert
    assert result.failure?
    assert_equal :blocked, result.type
    assert_empty runs
  end

  def test_order_is_act_then_catch_then_finally
    # arrange
    log = []
    klass = build_command("Users::Create") do
      act do
        log << :act
        raise Timeout::Error, "slow"
      end
      catch(Timeout::Error) do
        log << :catch
        failure(:timeout)
      end
      finally { log << :finally }
    end

    # act
    result = klass.call

    # assert
    assert_equal :timeout, result.type
    assert_equal %i[act catch finally], log
  end

  def test_finally_runs_after_successful_act
    # arrange
    log = []
    klass = build_command("Users::Create") do
      act { success }
      finally { log << :finally }
    end

    # act
    klass.call

    # assert
    assert_equal [:finally], log
  end

  def test_act_returning_non_result_raises_unexpected_result
    # arrange
    klass = build_command("Users::Create") { act { :ok } }

    # act
    error = assert_raises(Error::UnexpectedResult) { klass.call }

    # assert
    assert_equal "Users::Create act must return success(...) or failure(...), got :ok", error.message
  end

  def test_act_returning_nil_raises_unexpected_result
    # arrange
    klass = build_command("Users::Create") { act { nil } }

    # act
    error = assert_raises(Error::UnexpectedResult) { klass.call }

    # assert
    assert_equal "Users::Create act must return success(...) or failure(...), got nil", error.message
  end

  def test_act_returning_continue_raises_unexpected_result
    # arrange
    klass = build_command("Users::Create") { act { continue(x: 1) } }

    # act
    error = assert_raises(Error::UnexpectedResult) { klass.call }

    # assert
    assert_equal(
      "Users::Create act must return success(...) or failure(...); continue and skip_to only work in steps",
      error.message
    )
  end

  def test_act_returning_skip_to_raises_unexpected_result
    # arrange
    klass = build_command("Users::Create") { act { skip_to(:y) } }

    # act
    error = assert_raises(Error::UnexpectedResult) { klass.call }

    # assert
    assert_equal(
      "Users::Create act must return success(...) or failure(...); continue and skip_to only work in steps",
      error.message
    )
  end

  def test_act_returning_result_of_another_case
    # arrange
    other = build_command("Other::Case") { act { success(from: :other) } }
    klass = build_command("Users::Create") { act { other.call } }

    # act
    result = klass.call

    # assert
    assert result.success?
    assert_equal :other, result[:from]
  end

  def test_act_without_block_raises_argument_error
    # act
    error = assert_raises(ArgumentError) { build_command("Users::Create") { act } }

    # assert
    assert_equal "act needs a block", error.message
  end

  def test_act_after_step_raises_ambiguous_definition
    # act
    error = assert_raises(Error::AmbiguousDefinition) do
      build_command("Users::Create") do
        step(:a) { success }
        act { success }
      end
    end

    # assert
    assert_equal "Users::Create declares steps and cannot declare act", error.message
  end

  def test_act_after_inherited_step_raises_ambiguous_definition
    # arrange
    parent = build_command("Users::Base") { step(:a) { success } }

    # act
    error = assert_raises(Error::AmbiguousDefinition) do
      build_case("Users::Create", parent: parent) { act { success } }
    end

    # assert
    assert_equal "Users::Create declares steps and cannot declare act", error.message
  end

  def test_step_after_act_raises_ambiguous_definition
    # act
    error = assert_raises(Error::AmbiguousDefinition) do
      build_command("Users::Create") do
        act { success }
        step(:a) { success }
      end
    end

    # assert
    assert_equal "Users::Create declares act and cannot declare step :a", error.message
  end

  def test_step_after_inherited_act_raises_ambiguous_definition
    # arrange
    parent = build_command("Users::Base") { act { success } }

    # act
    error = assert_raises(Error::AmbiguousDefinition) do
      build_case("Users::Create", parent: parent) { step(:a) { success } }
    end

    # assert
    assert_equal "Users::Create declares act and cannot declare step :a", error.message
  end

  def test_act_after_call_raises_ambiguous_definition
    # act
    error = assert_raises(Error::AmbiguousDefinition) do
      build_command("Users::Create") do
        def call! = success

        act { success }
      end
    end

    # assert
    assert_equal "Users::Create defines call! and cannot declare act", error.message
  end

  def test_act_after_inherited_call_raises_ambiguous_definition
    # arrange
    parent = build_command("Users::Base") { def call! = success }

    # act
    error = assert_raises(Error::AmbiguousDefinition) do
      build_case("Users::Create", parent: parent) { act { success } }
    end

    # assert
    assert_equal "Users::Create defines call! and cannot declare act", error.message
  end

  def test_call_after_act_raises_ambiguous_definition
    # act
    error = assert_raises(Error::AmbiguousDefinition) do
      build_command("Users::Create") do
        act { success }

        def call! = success
      end
    end

    # assert
    assert_equal "Users::Create declares act and cannot define call!", error.message
  end

  def test_call_in_subclass_after_inherited_act_raises_ambiguous_definition
    # arrange
    parent = build_command("Users::Base") { act { success } }

    # act
    error = assert_raises(Error::AmbiguousDefinition) do
      build_case("Users::Create", parent: parent) { def call! = success }
    end

    # assert
    assert_equal "Users::Create declares act and cannot define call!", error.message
  end

  def test_act_twice_in_same_class_raises_ambiguous_definition
    # act
    error = assert_raises(Error::AmbiguousDefinition) do
      build_command("Users::Create") do
        act { success }
        act { success }
      end
    end

    # assert
    assert_equal "Users::Create declares act more than once", error.message
  end

  def test_subclass_overrides_act_without_affecting_parent
    # arrange
    base = build_command("Base") { act { success(from: :base) } }
    child = build_case("Child", parent: base) { act { success(from: :child) } }

    # act
    child_result = child.call
    base_result = base.call

    # assert
    assert_equal :child, child_result[:from]
    assert_equal :base, base_result[:from]
  end

  def test_subclass_inherits_act_when_not_overridden
    # arrange
    base = build_command("Base") { act { success(from: :base) } }
    child = build_case("Child", parent: base)

    # act
    result = child.call

    # assert
    assert_equal :base, result[:from]
  end

  def test_act_supports_early_return
    # arrange
    klass = build_command("Users::Create") do
      attributes :blocked
      act do
        return failure(:blocked) if blocked

        success
      end
    end

    # act
    blocked = klass.call(blocked: true)
    allowed = klass.call(blocked: false)

    # assert
    assert blocked.failure?
    assert_equal :blocked, blocked.type
    assert allowed.success?
  end

  def test_act_supports_next_as_early_return
    # arrange
    klass = build_command("Users::Create") do
      attributes :blocked
      act do
        next failure(:blocked) if blocked

        success
      end
    end

    # act
    blocked = klass.call(blocked: true)
    allowed = klass.call(blocked: false)

    # assert
    assert blocked.failure?
    assert_equal :blocked, blocked.type
    assert allowed.success?
  end

  def test_anonymous_class_act_twice_uses_inspect_in_message
    # arrange
    klass = Class.new(Lucid::Case::Command)
    klass.act { success }

    # act
    error = assert_raises(Error::AmbiguousDefinition) { klass.act { success } }

    # assert
    assert_equal "#{klass.inspect} declares act more than once", error.message
  end

  def test_anonymous_class_act_after_step_uses_inspect_in_message
    # arrange
    klass = Class.new(Lucid::Case::Command)
    klass.step(:a) { success }

    # act
    error = assert_raises(Error::AmbiguousDefinition) { klass.act { success } }

    # assert
    assert_equal "#{klass.inspect} declares steps and cannot declare act", error.message
  end

  def test_anonymous_class_step_after_act_uses_inspect_in_message
    # arrange
    klass = Class.new(Lucid::Case::Command)
    klass.act { success }

    # act
    error = assert_raises(Error::AmbiguousDefinition) { klass.step(:a) { success } }

    # assert
    assert_equal "#{klass.inspect} declares act and cannot declare step :a", error.message
  end

  def test_anonymous_class_call_after_act_uses_inspect_in_message
    # arrange
    klass = Class.new(Lucid::Case::Command)
    klass.act { success }

    # act
    error = assert_raises(Error::AmbiguousDefinition) do
      klass.class_eval { def call! = success }
    end

    # assert
    assert_equal "#{klass.inspect} declares act and cannot define call!", error.message
  end

  def test_act_in_subscriber_runs_inside_transaction
    # arrange
    seen = []
    klass = build_subscriber("Billing::OnApproved") do
      act do
        seen << User.connection.transaction_open?
        success
      end
    end
    event = Lucid::Case::Event.new(
      id: "e1", kind: :case, name: "enrollment.approve", source: "Enrollment::Approve", type: :ok, occurred_at: Time.now
    )

    # act
    klass.call(event: event)

    # assert
    assert_equal [true], seen
  end

  def test_case_without_body_raises_not_implemented_error
    # arrange
    klass = build_command("Users::Create")

    # act
    error = assert_raises(NotImplementedError) { klass.call }

    # assert
    assert_equal "Users::Create must declare act or steps", error.message
  end
end
