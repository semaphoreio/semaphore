class AddLastDigestToBuildStatusGuards < ActiveRecord::Migration[8.0]
  # Every status delivery locks a row of this table, so a blocked ALTER fails
  # fast instead of queueing deliveries behind it.
  def up
    execute "SET LOCAL lock_timeout = '5s'"
    add_column :build_status_guards, :last_digest, :string, null: true
  end

  def down
    remove_column :build_status_guards, :last_digest
  end
end
