class CreateAgentsAndReferences < ActiveRecord::Migration[8.1]
  def change
    create_table :agents do |t|
      t.string :name, null: false
      t.string :provider, null: false
      t.string :endpoint_url, null: false
      t.string :api_key_encrypted
      t.string :model_name, null: false
      t.text :system_prompt
      t.string :cost_tier, null: false, default: "free"
      t.jsonb :specialties, null: false, default: []
      t.string :status, null: false, default: "pending_test"
      t.datetime :last_health_check_at
      t.integer :avg_latency_ms
      t.text :last_error_message
      t.timestamps
    end

    add_index :agents, :status
    add_index :agents, [ :status, :cost_tier ]
    add_index :agents, :provider

    add_reference :tasks, :assigned_agent, null: true, foreign_key: { to_table: :agents, on_delete: :nullify }
    add_reference :agent_runs, :agent, null: true, foreign_key: { to_table: :agents, on_delete: :nullify }
  end
end
