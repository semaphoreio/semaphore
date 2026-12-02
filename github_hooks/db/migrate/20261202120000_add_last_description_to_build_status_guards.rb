class AddLastDescriptionToBuildStatusGuards < ActiveRecord::Migration[8.0]
  def change
    add_column :build_status_guards, :last_description, :text, null: true
  end
end
