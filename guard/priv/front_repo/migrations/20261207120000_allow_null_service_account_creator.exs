defmodule Guard.FrontRepo.Migrations.AllowNullServiceAccountCreator do
  use Ecto.Migration

  # service_accounts.creator_id references users with ON DELETE SET NULL, so the
  # column has to accept NULL for a creator to be able to delete their account.
  # 20250716010415 declares it nullable, but a database built from an earlier
  # revision of that migration can still carry NOT NULL. Dropping the constraint
  # is a no-op where the column is already nullable.
  def up do
    # Fail fast instead of queueing behind a long transaction and blocking every
    # other access to the table while waiting for the lock.
    execute("SET LOCAL lock_timeout = '5s'")
    execute("ALTER TABLE service_accounts ALTER COLUMN creator_id DROP NOT NULL")
  end

  def down, do: :ok
end
