class AddExternalAgentBridge < ActiveRecord::Migration[8.1]
  def up
    # External workers (Cursor, Claude Code, Antigravity) do not need REST push provider/endpoint/model fields.
    change_column_null :agents, :provider, true
    change_column_null :agents, :endpoint_url, true
    change_column_null :agents, :model_name, true

    change_table :agents, bulk: true do |t|
      t.string :slug
      t.string :agent_type, null: false, default: "external_worker"
      t.string :api_token_digest
      t.datetime :last_heartbeat_at
      t.bigint :current_task_id
    end

    # Backfill existing rows safely (if any exist in production DB)
    execute <<~SQL
      UPDATE agents
      SET
        slug = COALESCE(NULLIF(slug, ''), 'agent-' || id::text),
        agent_type = CASE WHEN provider IS NOT NULL AND endpoint_url IS NOT NULL THEN 'internal_llm' ELSE 'external_worker' END,
        api_token_digest = COALESCE(api_token_digest, md5(random()::text || clock_timestamp()::text || id::text))
      WHERE slug IS NULL OR api_token_digest IS NULL
    SQL

    change_column_null :agents, :slug, false
    change_column_null :agents, :api_token_digest, false

    add_index :agents, :slug, unique: true
    add_index :agents, :api_token_digest, unique: true
    add_index :agents, :agent_type
    add_index :agents, :current_task_id
    add_foreign_key :agents, :tasks, column: :current_task_id, on_delete: :nullify

    change_table :tasks, bulk: true do |t|
      t.string :external_execution_status, null: false, default: "unassigned"
      t.text :agent_result_summary
      t.jsonb :agent_artifacts, null: false, default: []
    end

    add_index :tasks, [ :external_execution_status, :assigned_agent_id ], name: "index_tasks_on_external_status_and_agent"
  end

  def down
    remove_index :tasks, name: "index_tasks_on_external_status_and_agent"
    change_table :tasks, bulk: true do |t|
      t.remove :external_execution_status, :agent_result_summary, :agent_artifacts
    end

    remove_foreign_key :agents, column: :current_task_id
    remove_index :agents, :current_task_id
    remove_index :agents, :agent_type
    remove_index :agents, :api_token_digest
    remove_index :agents, :slug
    change_table :agents, bulk: true do |t|
      t.remove :slug, :agent_type, :api_token_digest, :last_heartbeat_at, :current_task_id
    end

    change_column_null :agents, :provider, false
    change_column_null :agents, :endpoint_url, false
    change_column_null :agents, :model_name, false
  end
end
