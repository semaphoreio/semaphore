class AddExpiresAtToWorkflows < ActiveRecord::Migration[8.0]
  # Every received hook inserts into this table, so a blocked ALTER fails fast
  # instead of queueing the inserts behind it.
  def up
    execute "SET LOCAL lock_timeout = '5s'"
    add_column :workflows, :expires_at, :datetime, if_not_exists: true
  end

  def down
    remove_column :workflows, :expires_at, if_exists: true
  end
end
