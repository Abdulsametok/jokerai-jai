class AddHybridDecisionFieldsToAgentRuns < ActiveRecord::Migration[8.1]
  def change
    change_table :agent_runs, bulk: true do |t|
      t.string :execution_mode
      t.text :decision_reason
      t.float :confidence_score
    end

    add_index :agent_runs, :execution_mode
  end
end
