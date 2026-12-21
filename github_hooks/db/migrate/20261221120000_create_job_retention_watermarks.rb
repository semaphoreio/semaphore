class CreateJobRetentionWatermarks < ActiveRecord::Migration[8.0]
  def change
    create_table :job_retention_watermarks,
                 primary_key: [:organization_id, :cutoff_date],
                 if_not_exists: true do |t|
      t.uuid :organization_id, null: false
      t.datetime :cutoff_date, null: false
      t.datetime :effective_at, null: false
    end
  end
end
