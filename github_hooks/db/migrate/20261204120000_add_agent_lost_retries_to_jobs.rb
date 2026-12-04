class AddAgentLostRetriesToJobs < ActiveRecord::Migration[6.1]
  # Plain SQL in a short transaction of its own: add_column deallocates cached prepared
  # statements first, which can abort a surrounding transaction.
  disable_ddl_transaction!

  # How many times the job was put back in the queue because the machine under its agent
  # was taken back. Empty means never.
  # Where the column exists, jobs is not locked at all. Otherwise the ALTER gives up after
  # 5 s waiting for its exclusive lock instead of queueing every query on jobs behind it.
  def up
    return if column_exists?(:jobs, :agent_lost_retries)

    transaction do
      execute "SET LOCAL lock_timeout = '5s'"
      execute "ALTER TABLE jobs ADD COLUMN IF NOT EXISTS agent_lost_retries integer"
    end
  end

  def down
    return unless column_exists?(:jobs, :agent_lost_retries)

    transaction do
      execute "SET LOCAL lock_timeout = '5s'"
      execute "ALTER TABLE jobs DROP COLUMN IF EXISTS agent_lost_retries"
    end
  end
end
