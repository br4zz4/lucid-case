require "test_helper"
require "open3"
require "lucid/case/railtie"

class CallDeprecationTest < Minitest::Test
  def setup
    @original_behavior = Lucid::Case.deprecator.behavior
    @messages = []
    messages = @messages
    Lucid::Case.deprecator.behavior = [proc { |message, *| messages << message }]
  end

  def teardown
    Lucid::Case.deprecator.behavior = @original_behavior
  end

  def test_deprecator_is_an_active_support_deprecator
    # assert
    assert_kind_of ActiveSupport::Deprecation, Lucid::Case.deprecator
    assert_same Lucid::Case.deprecator, Lucid::Case.deprecator
  end

  def test_defining_call_bang_emits_a_single_warning
    # act
    build_case("Legacy::Charge") do
      def call! = success(a: 1)
    end

    # assert
    assert_equal 1, @messages.size
    assert_includes @messages.first, "Legacy::Charge"
    assert_includes @messages.first, "act do ... end"
    assert_includes @messages.first, "1.0"
  end

  def test_call_bang_still_works
    # arrange
    klass = build_case("Legacy::Charge") do
      def call! = success(a: 1)
    end

    # act
    result = klass.call

    # assert
    assert result.success?
    assert_equal 1, result[:a]
  end

  def test_warning_in_command_subclass
    # act
    build_case("Legacy::Command", parent: Lucid::Case::Command) do
      def call! = success
    end

    # assert
    assert_equal 1, @messages.size
    assert_includes @messages.first, "Legacy::Command"
  end

  def test_redefining_call_bang_does_not_repeat_the_warning
    # act
    build_case("Legacy::Charge") do
      def call! = success(a: 1)
      def call! = success(a: 2)
    end

    # assert
    assert_equal 1, @messages.size
  end

  def test_define_method_call_bang_does_not_repeat_the_warning
    # act
    build_case("Legacy::Charge") do
      def call! = success(a: 1)
      define_method(:call!) { success(a: 2) }
    end

    # assert
    assert_equal 1, @messages.size
  end

  def test_define_method_call_bang_alone_warns_once
    # act
    build_case("Legacy::Charge") do
      define_method(:call!) { success(a: 1) }
    end

    # assert
    assert_equal 1, @messages.size
    assert_includes @messages.first, "Legacy::Charge"
  end

  def test_each_class_warns_once
    # act
    build_case("Legacy::A") { def call! = success }
    build_case("Legacy::B") { def call! = success }

    # assert
    assert_equal 2, @messages.size
    assert_includes @messages.first, "Legacy::A"
    assert_includes @messages.last, "Legacy::B"
  end

  def test_subclass_redefining_call_bang_warns_for_its_own_class
    # arrange
    parent = build_case("Legacy::Parent") { def call! = success }
    @messages.clear

    # act
    build_case("Legacy::Child", parent: parent) { def call! = success }

    # assert
    assert_equal 1, @messages.size
    assert_includes @messages.first, "Legacy::Child"
  end

  def test_lucid_case_itself_does_not_warn
    # arrange
    lib = File.expand_path("../../../lib", __dir__)

    # act
    _, stderr, status = Open3.capture3(RbConfig.ruby, "-I", lib, "-e", 'require "lucid/case"')

    # assert
    assert status.success?, stderr
    refute_match(/DEPRECATION/i, stderr)
  end

  def test_case_with_act_does_not_warn
    # act
    klass = build_case("Modern::Charge") do
      act { success(a: 1) }
    end
    result = klass.call

    # assert
    assert_empty @messages
    assert result.success?
  end

  def test_case_with_steps_does_not_warn
    # act
    build_case("Modern::Steps") do
      step(:only) { success }
    end

    # assert
    assert_empty @messages
  end

  def test_other_methods_do_not_warn
    # act
    build_case("Modern::Helpers") do
      act { success }

      private

      def helper = 1
    end

    # assert
    assert_empty @messages
  end

  def test_anonymous_class_does_not_break_and_warns_once
    # act
    klass = Class.new(Lucid::Case) do
      def call! = success(a: 1)
    end

    # assert
    assert_equal 1, @messages.size
    assert_includes @messages.first, "act do ... end"
    assert klass.call.success?
  end

  def test_deprecator_can_be_made_to_raise
    # arrange
    Lucid::Case.deprecator.behavior = :raise

    # act & assert
    assert_raises(ActiveSupport::DeprecationException) do
      build_case("Legacy::Charge") do
        def call! = success
      end
    end
  end

  def test_call_bang_after_act_raises_ambiguous_definition_not_deprecation
    # arrange
    Lucid::Case.deprecator.behavior = :raise

    # act & assert
    error = assert_raises(Lucid::Case::Error::AmbiguousDefinition) do
      build_case("Mixed::Act") do
        act { success }
        def call! = success
      end
    end
    refute_kind_of ActiveSupport::DeprecationException, error
  end

  def test_call_bang_after_step_raises_ambiguous_definition_not_deprecation
    # arrange
    Lucid::Case.deprecator.behavior = :raise

    # act & assert
    error = assert_raises(Lucid::Case::Error::AmbiguousDefinition) do
      build_case("Mixed::Step") do
        step(:only) { success }
        def call! = success
      end
    end
    refute_kind_of ActiveSupport::DeprecationException, error
  end

  def test_call_bang_after_act_or_step_emits_no_warning
    # act
    [
      -> { build_case("Mixed::ActWarn") { act { success }; def call! = success } },
      -> { build_case("Mixed::StepWarn") { step(:only) { success }; def call! = success } }
    ].each do |definition|
      assert_raises(Lucid::Case::Error::AmbiguousDefinition, &definition)
    end

    # assert
    assert_empty @messages
  end

  def test_railtie_registers_the_deprecator_in_the_app
    # arrange
    initializer = Lucid::Case::Railtie.initializers.find { |i| i.name == "lucid_case.deprecator" }
    deprecators = {}
    app = Struct.new(:deprecators).new(deprecators)

    # act
    refute_nil initializer
    initializer.bind(Lucid::Case::Railtie.instance).run(app)

    # assert
    assert_same Lucid::Case.deprecator, deprecators[:lucid_case]
  end
end
