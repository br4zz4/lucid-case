require "test_helper"
require "active_model"

class ErrorMessagesModel
  include ActiveModel::Model

  attr_accessor :name

  validates :name, presence: true
end

class ResultTest < Minitest::Test
  def success_result(**content)
    Lucid::Case::Result.new(success: true, type: :ok, content: content)
  end

  def failure_result(type = :error, **content)
    Lucid::Case::Result.new(success: false, type: type, content: content)
  end

  def test_success_flags
    # arrange
    result = success_result(id: 1)

    # act
    flags = [result.success?, result.failure?, result.type]

    # assert
    assert_equal [true, false, :ok], flags
  end

  def test_failure_flags
    # arrange
    result = failure_result(:not_found, id: 1)

    # act
    flags = [result.success?, result.failure?, result.type]

    # assert
    assert_equal [false, true, :not_found], flags
  end

  def test_content_accessors
    # arrange
    result = success_result(id: 1, name: "Ana")

    # act
    values = [result.content, result.data, result[:id], result[:name], result.to_h]

    # assert
    assert_equal [{ id: 1, name: "Ana" }, { id: 1, name: "Ana" }, 1, "Ana", { id: 1, name: "Ana" }], values
  end

  def test_missing_key_is_nil
    # arrange
    result = success_result(id: 1)

    # act
    value = result[:other]

    # assert
    assert_nil value
  end

  def test_on_success_runs_block_and_returns_self
    # arrange
    result = success_result(id: 1)
    received = nil

    # act
    returned = result.on_success { |r| received = r }

    # assert
    assert_same result, returned
    assert_same result, received
  end

  def test_on_success_skips_block_on_failure
    # arrange
    result = failure_result(:x)
    called = false

    # act
    result.on_success { called = true }

    # assert
    refute called
  end

  def test_on_failure_without_type_runs_for_any_failure
    # arrange
    result = failure_result(:x)
    called = false

    # act
    returned = result.on_failure { called = true }

    # assert
    assert called
    assert_same result, returned
  end

  def test_on_failure_with_matching_type_runs
    # arrange
    result = failure_result(:not_found, id: 1)
    received = nil

    # act
    result.on_failure(:not_found) { |r| received = r[:id] }

    # assert
    assert_equal 1, received
  end

  def test_on_failure_with_other_type_skips
    # arrange
    result = failure_result(:not_found)
    called = false

    # act
    result.on_failure(:other) { called = true }

    # assert
    refute called
  end

  def test_on_failure_skips_on_success
    # arrange
    result = success_result
    called = false

    # act
    result.on_failure { called = true }

    # assert
    refute called
  end

  def test_callbacks_are_chainable
    # arrange
    result = failure_result(:not_found, id: 1)
    calls = []

    # act
    result.on_success { calls << :success }
          .on_failure(:other) { calls << :other }
          .on_failure(:not_found) { calls << :not_found }

    # assert
    assert_equal [:not_found], calls
  end

  def test_deconstruct_keys_with_hash_pattern
    # arrange
    result = failure_result(:not_found, id: 1)

    # act
    matched = case result
              in { type: :not_found, id: } then id
              else :no_match
              end

    # assert
    assert_equal 1, matched
  end

  def test_deconstruct_keys_exposes_success
    # arrange
    result = success_result(user: "Ana")

    # act
    matched = case result
              in { success: true, user: } then user
              else :no_match
              end

    # assert
    assert_equal "Ana", matched
  end

  def test_not_cached_by_default
    # arrange
    result = success_result

    # act
    cached = result.cached?

    # assert
    refute cached
    assert_nil result.cached_at
    assert_nil result.expires_at
  end

  def test_result_is_frozen
    # arrange
    result = success_result(id: 1)

    # act
    frozen = [result.frozen?, result.content.frozen?]

    # assert
    assert_equal [true, true], frozen
  end

  def test_content_does_not_alias_input
    # arrange
    source = { id: 1 }
    result = Lucid::Case::Result.new(success: true, type: :ok, content: source)

    # act
    source[:id] = 2

    # assert
    assert_equal 1, result[:id]
  end

  def invalid_model_errors
    model = ErrorMessagesModel.new
    model.validate
    model.errors
  end

  def messages_both_ways(result)
    [result.errors.messages, Lucid::Case::Result::Error.messages(result)]
  end

  def test_errors_messages_is_empty_on_success
    # arrange
    result = success_result(id: 1)

    # act
    messages = messages_both_ways(result)

    # assert
    assert_equal [[], []], messages
  end

  def test_errors_messages_is_empty_without_errors
    # arrange
    result = failure_result(:invalid)

    # act
    messages = messages_both_ways(result)

    # assert
    assert_equal [[], []], messages
  end

  def test_errors_messages_from_active_model_errors
    # arrange
    errors = invalid_model_errors
    result = failure_result(:invalid, errors: errors)

    # act
    messages = messages_both_ways(result)

    # assert
    refute_empty errors.full_messages
    assert_equal [errors.full_messages, errors.full_messages], messages
  end

  def test_errors_messages_from_array_of_strings
    # arrange
    result = failure_result(:invalid, errors: ["Name is blank", "Age is invalid"])

    # act
    messages = messages_both_ways(result)

    # assert
    assert_equal [["Name is blank", "Age is invalid"], ["Name is blank", "Age is invalid"]], messages
  end

  def test_errors_messages_converts_array_items_with_to_s
    # arrange
    result = failure_result(:invalid, errors: [:blank, 42, "text"])

    # act
    messages = messages_both_ways(result)

    # assert
    assert_equal [%w[blank 42 text], %w[blank 42 text]], messages
  end

  def test_errors_messages_from_single_string
    # arrange
    result = failure_result(:invalid, errors: "Something went wrong")

    # act
    messages = messages_both_ways(result)

    # assert
    assert_equal [["Something went wrong"], ["Something went wrong"]], messages
  end

  def test_errors_key_returns_original_object
    # arrange
    errors = invalid_model_errors
    result = failure_result(:invalid, errors: errors)

    # act
    value = result[:errors]

    # assert
    assert_same errors, value
  end

  def test_errors_is_never_nil
    # arrange
    result = success_result(id: 1)

    # act
    errors = result.errors

    # assert
    assert_kind_of Lucid::Case::Result::Error, errors
    assert_nil errors.original
  end

  def test_errors_original_returns_what_the_case_gave
    # arrange
    errors = invalid_model_errors
    result = failure_result(:invalid, errors: errors)

    # act
    original = result.errors.original

    # assert
    assert_same errors, original
  end

  def test_errors_empty_is_true_without_errors
    # arrange
    result = failure_result(:invalid)

    # act
    empty = result.errors.empty?

    # assert
    assert empty
  end

  def test_errors_empty_is_false_with_messages
    # arrange
    result = failure_result(:invalid, errors: invalid_model_errors)

    # act
    empty = result.errors.empty?

    # assert
    refute empty
  end

  def test_errors_delegates_to_active_model_errors
    # arrange
    errors = invalid_model_errors
    result = failure_result(:invalid, errors: errors)

    # act
    name_errors = result.errors[:name]

    # assert
    assert_equal errors[:name], name_errors
    refute_empty name_errors
  end

  def test_errors_responds_to_methods_of_the_original
    # arrange
    result = failure_result(:invalid, errors: invalid_model_errors)

    # act
    responses = [result.errors.respond_to?(:full_messages), result.errors.respond_to?(:added?), result.errors.respond_to?(:nope)]

    # assert
    assert_equal [true, true, false], responses
  end

  def test_errors_raises_no_method_error_for_unknown_method
    # arrange
    result = failure_result(:invalid, errors: ["x"])

    # act
    error = assert_raises(NoMethodError) { result.errors.nope }

    # assert
    assert_match(/nope/, error.message)
  end

  def test_errors_forwards_blocks_to_the_original
    # arrange
    result = failure_result(:invalid, errors: %w[a b])

    # act
    mapped = result.errors.map(&:upcase)

    # assert
    assert_equal %w[A B], mapped
  end

  def test_cannot_mutate_result
    # arrange
    result = success_result(id: 1)

    # act
    error = assert_raises(FrozenError) { result.instance_variable_set(:@type, :changed) }

    # assert
    assert_kind_of FrozenError, error
  end
end
