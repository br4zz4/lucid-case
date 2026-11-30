require "rails/generators"
require "rails/generators/migration"

module Lucid
  class Case
    module Generators
      # Creates the migration that moves the outbox from the 1.x format to the 2.0 one.
      #
      #   bin/rails g lucid:case:upgrade
      #
      # Pending rows keep their content as the new payload (a Subscriber takes the attributes it asks for from it) and
      # delivered rows are deleted.
      class UpgradeGenerator < ::Rails::Generators::Base
        include ::Rails::Generators::Migration

        source_root File.expand_path("templates", __dir__)
        namespace "lucid:case:upgrade"
        desc "Creates the migration that normalizes lucid_case_events for lucid-case 2.0"

        def self.next_migration_number(dirname)
          next_number = Time.now.utc.strftime("%Y%m%d%H%M%S")
          existing = Dir.glob(File.join(dirname, "*.rb")).map { |path| File.basename(path)[/\A\d+/].to_i }.max.to_i
          [next_number.to_i, existing + 1].max.to_s
        end

        def create_upgrade_migration
          migration_template "upgrade_lucid_case_events.rb.tt", "db/migrate/upgrade_lucid_case_events.rb"
        end

        private

        def migration_version
          "[#{ActiveRecord::Migration.current_version}]"
        end
      end
    end
  end
end
