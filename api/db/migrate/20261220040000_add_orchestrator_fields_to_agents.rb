class AddOrchestratorFieldsToAgents < ActiveRecord::Migration[8.1]
  def change
    change_table :agents, bulk: true do |t|
      t.boolean :is_system_default, null: false, default: false
      t.string :orchestrator_role, null: false, default: "worker"
      t.integer :priority_order, null: false, default: 100
    end

    add_index :agents, [ :agent_type, :orchestrator_role, :priority_order ], name: "index_agents_on_type_role_priority"
  end
end
