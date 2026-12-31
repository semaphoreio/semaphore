class AllowNullServiceAccountCreator < ActiveRecord::Migration[8.0]
  # service_accounts.creator_id references users with ON DELETE SET NULL, so the
  # column has to accept NULL for a creator to be able to delete their account.
  # A database built from an earlier revision of the create migration can still
  # carry NOT NULL. Dropping the constraint is a no-op where the column is
  # already nullable.
  def up
    # Fail fast instead of queueing behind a long transaction and blocking every
    # other access to the table while waiting for the lock.
    execute "SET LOCAL lock_timeout = '5s'"
    change_column_null :service_accounts, :creator_id, true
  end

  def down
  end
end
