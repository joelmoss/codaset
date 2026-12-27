# frozen_string_literal: true

require 'sidekiq/web'

Rails.application.routes.draw do
  if Rails.env.development?
    mount LetterThief::Engine => '/letter_thief'
    get 'demo' => 'demo#show', as: :demo
  end

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise
  # 500. Can be used by load balancers and uptime monitors to verify that the app is live.
  get 'up' => 'rails/health#show', as: :rails_health_check

  installer = 'https://github.com/joelmoss/codaset/releases/latest/download/install.sh'
  get 'cli/install.sh', format: false, to: redirect(installer, status: 302)

  # Sidekiq's dashboard has independent HTTP Basic auth. The login lives under
  # `sidekiq_web` (username, password) in the credentials; with
  # no password set, every request is refused.
  mount(Rack::Auth::Basic.new(Sidekiq::Web, 'Sidekiq') do |username, password|
    expected = Rails.application.credentials.sidekiq_web || {}
    expected[:password].present? &&
      (ActiveSupport::SecurityUtils.secure_compare(username, expected[:username].to_s) &
       ActiveSupport::SecurityUtils.secure_compare(password, expected[:password].to_s))
  end => '/sidekiq')

  get '.well-known/oauth-authorization-server', to: 'oauth/provider#metadata', format: false
  get '.well-known/oauth-protected-resource/mcp', to: 'oauth/provider#resource', format: false
  get '.well-known/oauth-protected-resource', to: 'oauth/provider#resource', format: false
  namespace :oauth do
    get :authorize, to: 'authorizations#new', as: :authorization
    post :authorize, to: 'authorizations#create'
    post :register, to: 'provider#register'
    post :token, to: 'provider#token'
    post :revoke, to: 'provider#revoke'
    resources :connections, only: %i[index destroy]
  end
  match '/mcp', to: ->(env) { HostedMcp.call(env) }, via: %i[get post delete], format: false

  namespace :api, defaults: { format: :json } do
    namespace :v1 do
      get :context, to: 'discovery#context'
      get :organisations, to: 'discovery#organisations'
      get 'organisations/:organisation_id/members', to: 'discovery#members'
      get :projects, to: 'discovery#projects'
      get :workflows, to: 'discovery#workflows'
      get 'workflows/:id', to: 'discovery#workflow'
      resources :cards, only: %i[index show create] do
        patch '', on: :member, action: :update
        post :assign, on: :member
        post :move, on: :member
        post :relocate, on: :member
        post :close, on: :member
        post :reopen, on: :member
        post :undo, on: :member
        get :resolve, on: :collection
        get :comments, on: :member
        post :comments, on: :member, action: :add_comment
        patch 'comments/:comment_id', on: :member, action: :edit_comment
        delete 'comments/:comment_id', on: :member, action: :delete_comment
        get :activity, on: :member
        get :children, on: :member
        post :children, on: :member, action: :create_child
        post 'children/reorder', on: :member, action: :reorder_child
        post 'next-child', on: :member, action: :next_child
        post 'next-child/claim', on: :member, action: :claim_next_child
        post :parent, on: :member, action: :set_parent
        get :blockers, on: :member
        post :blockers, on: :member, action: :add_blocker
        delete 'blockers/:blocker_id', on: :member, action: :remove_blocker
        get 'blocked-cards', on: :member, action: :blocked_cards
        get :related, on: :member
        post :related, on: :member, action: :add_related
        delete 'related/:related_id', on: :member, action: :remove_related
      end
    end
  end

  resource :session, only: %i[new create destroy] do
    get :verify
    # Rails filters token query parameters in request logs, but not URL path segments.
    get 'verify/link', to: 'sessions#create', as: :magic
  end
  resources :one_time_passcodes, only: :create

  resources :organisations, only: %i[index new create show edit update destroy] do
    resources :projects, only: %i[new create show edit update destroy] do
      # The Overview is now the project page's By category layout. Old links keep their filters.
      get :overview, on: :member, to: redirect { |path, request|
        query = request.query_parameters.slice('children', 'blocked').merge(layout: 'board')
        "/organisations/#{path[:organisation_id]}/projects/#{path[:id]}?#{query.to_query}"
      }
      # Its settings, a page for each section. `edit` is the first, its name and code.
      get 'edit/:section', on: :member, action: :edit, as: :settings,
                           constraints: { section: /workflows|admins|delete/ }
      get 'suggested-code', on: :collection, action: :suggested_code, as: :suggested_code

      # Making a member an admin of the project alone, or not (Projects::SetAdmin). `:id` is the
      # member's user id.
      resources :admins, only: :update, controller: 'project_admins'

      # Which workflows the project uses, each change a command (Projects::*). Removing one
      # previews where its cards land first.
      resources :workflows, only: %i[create destroy], controller: 'project_workflows' do
        member do
          get :removal
          patch :default
        end
      end
    end
    # Its settings, a page for each section. `edit` is the first, its name.
    get 'edit/:section', on: :member, action: :edit, as: :settings,
                         constraints: { section: /members|workflows|delete/ }
    # Whether every member may manage the organisation's workflows. A command, like every write.
    resource :workflow_setting, only: :update, controller: 'organisation_workflow_settings'
    # Making a member an admin, or not (Organisations::SetAdmin). `:id` is the member's user id.
    resources :members, only: :update, controller: 'organisation_members'
  end

  # Status and closure change only through commands (ADR 0003), each its own endpoint.
  resources :cards do
    member do
      patch :move
      patch :close
      patch :reopen
      patch :undo
      # Another project or workflow (Card::Relocate), with a preview of where it lands.
      get :relocation
      patch :relocate
    end
    # What a person has to see before an action goes ahead, and the button that finishes it.
    resource :confirmation, only: :show, controller: 'card_confirmations'
    # The cards linked for context; what this card waits for, and what waits for it.
    resources :relations, only: %i[new create destroy], controller: 'card_relations'
    resources :dependencies, only: %i[new create destroy], controller: 'card_dependencies'
    # The card this one is a child of (Card::SetParent), with a search to pick it from.
    resource :parent, only: %i[edit update destroy], controller: 'card_parents'
    # Its children: a new one (Card::CreateChild), or an existing card found by a search.
    resources :children, only: %i[new create update], controller: 'card_children' do
      get :search, on: :collection
      patch :reorder, on: :member
    end
    # Commenting, each write a command (Card::AddComment and the rest).
    resources :comments, only: %i[create update destroy]
  end

  # The workflow editor. Every edit is a command (ADR 0003), posted to one endpoint by name.
  # `create` is New workflow: a blank one, in the organisation picked.
  resources :workflows, only: %i[index show create] do
    resources :edits, only: :create, controller: 'workflow_edits'
    # An independent copy, in the same organisation.
    resource :duplicate, only: :create, controller: 'workflow_duplicates'
    # Archiving moves its cards to another workflow first, with a preview.
    resource :archive, only: %i[new create], controller: 'workflow_archives'
    # An update offered to a linked copy, previewed; accepting it is an edit like any other.
    resource :update, only: :show, controller: 'workflow_updates'
  end
  # The gallery: templates and shared workflows, linked into one of your organisations.
  resources :linked_copies, only: %i[new create]

  root 'home#show'
end
