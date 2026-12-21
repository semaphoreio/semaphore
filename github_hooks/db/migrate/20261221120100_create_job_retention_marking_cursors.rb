class CreateJobRetentionMarkingCursors < ActiveRecord::Migration[8.0]
  def change
    create_table :job_retention_marking_cursors,
                 primary_key: :organization_id,
                 id: :uuid,
                 default: nil,
                 if_not_exists: true do |t|
      t.datetime :created_at, null: false
      t.uuid :job_id, null: false
    end
  end
end
