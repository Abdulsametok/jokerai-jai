Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  namespace :api do
    get "health" => "health#show"
    post "health/job_check" => "health#create_job_check"
    get "health/job_check/:id" => "health#show_job_check"

    resource :session, only: %i[show create destroy]
    post "session/github" => "sessions#github_login"
    get "me" => "sessions#show"
    resources :users, only: %i[index create]

    resources :projects, only: %i[index show create update destroy] do
      get :events, on: :member
      resources :members, only: %i[create destroy]
      resources :sections, only: %i[create update]
      resources :tasks, only: :create
      resources :webhooks, controller: "project_webhooks", only: %i[index create update destroy] do
        post :test, on: :member
      end
      post "breakdown/preview", to: "task_breakdowns#preview"
      post "breakdown/apply", to: "task_breakdowns#apply"
      post "github/link", to: "github#link_project"
      delete "github/link", to: "github#unlink_project"
      post "github/install_workflow", to: "github#install_workflow"
    end

    resources :tasks, only: %i[show update destroy] do
      post :move, on: :member
      resources :comments, only: :create
      post :agent_run, to: "agent_runs#create"
    end

    resources :goals, only: %i[index show create] do
      post :accept, on: :member
      post :replan, on: :member
    end

    resources :artifacts, only: [] do
      post :approve, on: :member
      post :approve_and_dispatch, on: :member
      post :reject, on: :member
    end

    resources :agents, only: %i[index create update destroy] do
      post :test, on: :member
      post :promote_primary, on: :member
    end

    scope :external_agents do
      post "heartbeat", to: "external_agents#heartbeat"
      get "tasks/next", to: "external_agents#next_task"
      post "tasks/:id/complete", to: "external_agents#complete_task"
      post "tasks/:id/fail", to: "external_agents#fail_task"
    end

    scope :github do
      get "status", to: "github#status"
      post "connect", to: "github#connect"
      delete "disconnect", to: "github#disconnect"
      get "repos", to: "github#repos"
      post "repos", to: "github#create_repo"
      get "actions/tasks/:id", to: "github_actions#show_task"
      post "actions/tasks/:id/callback", to: "github_actions#callback"
    end

    get "ai/usage" => "ai_usage#show"
    get "ai/eval" => "ai_eval#show"
    post "ai/eval/run" => "ai_eval#run"
    post "ai/simulate" => "ai_eval#simulate"
    get "analytics" => "analytics#show"

    get "my_tasks" => "my_tasks#index"

    resources :notifications, only: :index do
      post :read, on: :member
      post :read_all, on: :collection
    end

    namespace :admin do
      post "demo_reset" => "demo_resets#create"
    end
  end
end
