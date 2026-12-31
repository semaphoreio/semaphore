class AddJobsOrganizationIdCreatedAtExpiringIndex < ActiveRecord::Migration[6.1]
  disable_ddl_transaction!

  INDEX_NAME = "index_jobs_on_organization_id_and_created_at_expiring".freeze

  # A valid index with this name is kept as is. An INVALID one, left by an
  # interrupted concurrent build, is dropped and rebuilt: if_not_exists
  # alone would accept it, and the planner never uses an invalid index.
  #
  # On a large jobs table, building the index by hand first (CREATE INDEX
  # CONCURRENTLY with the same name and definition, then check indisvalid)
  # is required, not optional. Migrations run at application boot, and a
  # build that outlives the boot (liveness probe, restart) is interrupted
  # and leaves an INVALID index, which the next boot drops and builds
  # again, so the build would restart on every boot.
  def up
    remove_index :jobs, name: INDEX_NAME, algorithm: :concurrently if invalid_index?

    add_index :jobs,
              %i[organization_id created_at],
              name: INDEX_NAME,
              algorithm: :concurrently,
              where: "expires_at IS NOT NULL",
              if_not_exists: true
  end

  def down
    remove_index :jobs, name: INDEX_NAME, algorithm: :concurrently, if_exists: true
  end

  private

  def invalid_index?
    select_value(<<~SQL.squish).present?
      SELECT 1 FROM pg_index
      WHERE indexrelid = to_regclass(#{quote(INDEX_NAME)}) AND NOT indisvalid
    SQL
  end
end
