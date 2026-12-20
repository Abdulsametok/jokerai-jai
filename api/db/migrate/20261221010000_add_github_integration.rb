class AddGithubIntegration < ActiveRecord::Migration[8.1]
  def change
    change_table :users, bulk: true do |t|
      t.string :github_username
      t.string :github_access_token_encrypted
      t.datetime :github_connected_at
    end

    change_table :projects, bulk: true do |t|
      t.string :github_repo_full_name
      t.string :github_repo_url
      t.string :github_default_branch, default: "main", null: false
      t.boolean :github_workflow_installed, default: false, null: false
    end

    change_table :tasks, bulk: true do |t|
      t.string :github_workflow_run_url
      t.string :github_pr_url
      t.string :github_branch
    end

    add_index :projects, :github_repo_full_name
  end
end
