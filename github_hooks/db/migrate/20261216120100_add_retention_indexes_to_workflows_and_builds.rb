class AddRetentionIndexesToWorkflowsAndBuilds < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  INDEXES = [
    [:workflows, :expires_at, { name: "index_workflows_on_expires_not_null", where: "expires_at IS NOT NULL" }],
    [:workflows, %i[organization_id created_at], { name: "index_workflows_on_organization_id_and_created_at" }],
    [:builds, :hook_id, { name: "index_builds_on_hook_id" }]
  ].freeze

  def up
    INDEXES.each do |table, columns, options|
      refuse_invalid_index(options[:name])
      add_index table, columns, **options, algorithm: :concurrently, if_not_exists: true
    end
  end

  def down
    INDEXES.each do |table, _columns, options|
      remove_index table, name: options[:name], algorithm: :concurrently, if_exists: true
    end
  end

  private

  # An interrupted concurrent build leaves the index in place but unusable,
  # and if_not_exists would then skip it for good.
  def refuse_invalid_index(name)
    invalid = select_value(<<~SQL.squish)
      SELECT 1 FROM pg_index
      WHERE indexrelid = to_regclass(#{quote(name)}) AND NOT indisvalid
    SQL

    raise "Index #{name} is invalid: drop it and run the migration again" if invalid
  end
end
