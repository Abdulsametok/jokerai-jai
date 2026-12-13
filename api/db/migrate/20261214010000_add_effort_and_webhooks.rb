class AddEffortAndWebhooks < ActiveRecord::Migration[8.1]
  def change
    change_table :tasks, bulk: true do |t|
      t.decimal :estimated_hours, precision: 5, scale: 1
      t.string :effort_size
    end

    create_table :project_webhooks do |t|
      t.references :project, null: false, foreign_key: { on_delete: :cascade }
      t.string :name, null: false
      t.string :provider, null: false, default: "slack"
      t.string :url, null: false
      t.string :events, array: true, null: false, default: %w[approval_requested agent_blocked human_handoff]
      t.boolean :active, null: false, default: true
      t.integer :last_status
      t.text :last_error
      t.datetime :last_delivered_at
      t.timestamps
    end

    create_table :webhook_deliveries do |t|
      t.references :project_webhook, null: false, foreign_key: { on_delete: :cascade }
      t.string :event, null: false
      t.integer :status_code
      t.boolean :success, null: false, default: false
      t.text :error
      t.string :payload_summary
      t.datetime :delivered_at, null: false
      t.timestamps
    end
  end
end
