require "test_helper"
require "rails/generators/test_case"
require "generators/lucid/case/upgrade/upgrade_generator"

class UpgradeGeneratorTest < Rails::Generators::TestCase
  tests Lucid::Case::Generators::UpgradeGenerator
  destination File.expand_path("../../tmp/generators", __dir__)
  setup :prepare_destination

  def setup
    super
    Lucid::Case.reset_configuration!
    Lucid::Case::Events::Record.reset_column_information
    Lucid::Case::Events::Record.delete_all
    Object.send(:remove_const, :UpgradeLucidCaseEvents) if Object.const_defined?(:UpgradeLucidCaseEvents)
  end

  def teardown
    Lucid::Case::Events::Record.delete_all
    Object.send(:remove_const, :UpgradeLucidCaseEvents) if Object.const_defined?(:UpgradeLucidCaseEvents)
    super
  end

  def insert_row(uuid:, payload:, delivered_at: nil)
    Lucid::Case::Events::Record.create!(
      uuid: uuid, kind: "case", name: "organization.create", source: "Organization::Create", result_type: "ok", success: true,
      payload: payload, context: {}, occurred_at: Time.current, created_at: Time.current, delivered_at: delivered_at
    )
  end

  def run_generated_migration
    run_generator
    path = Dir.glob(File.join(destination_root, "db/migrate/*_upgrade_lucid_case_events.rb")).sole
    load path
    ActiveRecord::Migration.suppress_messages { UpgradeLucidCaseEvents.new.migrate(:up) }
  end

  test "is reachable as lucid:case:upgrade" do
    # arrange
    # act
    namespace = Lucid::Case::Generators::UpgradeGenerator.namespace

    # assert
    assert_equal "lucid:case:upgrade", namespace
  end

  test "creates the timestamped upgrade migration" do
    # arrange
    # act
    run_generator

    # assert
    assert_migration "db/migrate/upgrade_lucid_case_events.rb", /class UpgradeLucidCaseEvents < ActiveRecord::Migration/
  end

  test "migration is irreversible" do
    # arrange
    # act
    run_generator

    # assert
    assert_migration "db/migrate/upgrade_lucid_case_events.rb" do |content|
      assert_match(/IrreversibleMigration/, content)
    end
  end

  test "migration keeps the content of pending rows as the payload" do
    # arrange
    insert_row(uuid: "pending-1", payload: [{ "params" => { "password" => "123456" } }, { "resource" => 1, "extra" => "x" }])
    insert_row(uuid: "pending-2", payload: [{}, { "organization" => { "_aj_globalid" => "gid://lucid-case-test/Order/9" } }])

    # act
    run_generated_migration

    # assert
    records = Lucid::Case::Events::Record.order(:id)
    assert_equal({ "resource" => 1, "extra" => "x" }, records.first.payload)
    assert_equal({ "organization" => { "_aj_globalid" => "gid://lucid-case-test/Order/9" } }, records.second.payload)
    refute_includes records.map(&:payload).to_s, "123456"
  end

  test "migration deletes the delivered rows" do
    # arrange
    insert_row(uuid: "delivered-1", payload: [{}, { "resource" => 1 }], delivered_at: 1.hour.ago)
    insert_row(uuid: "pending-1", payload: [{}, { "resource" => 2 }])

    # act
    run_generated_migration

    # assert
    assert_equal ["pending-1"], Lucid::Case::Events::Record.pluck(:uuid)
  end

  test "migration leaves rows already in the 2.0 format untouched" do
    # arrange
    insert_row(uuid: "pending-1", payload: { "resource" => 2 })

    # act
    run_generated_migration

    # assert
    assert_equal({ "resource" => 2 }, Lucid::Case::Events::Record.sole.payload)
  end

  test "migration cannot be reversed" do
    # arrange
    run_generator
    load Dir.glob(File.join(destination_root, "db/migrate/*_upgrade_lucid_case_events.rb")).sole

    # act
    # assert
    assert_raises(ActiveRecord::IrreversibleMigration) { UpgradeLucidCaseEvents.new.down }
  end
end
