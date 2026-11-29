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

  # Sidekiq's dashboard, behind HTTP Basic auth and outside the WIP gate, because production runs
  # without WIP. The login lives under `sidekiq_web` (username, password) in the credentials; with
  # no password set, every request is refused.
  mount(Rack::Auth::Basic.new(Sidekiq::Web, 'Sidekiq') do |username, password|
    expected = Rails.application.credentials.sidekiq_web || {}
    expected[:password].present? &&
      (ActiveSupport::SecurityUtils.secure_compare(username, expected[:username].to_s) &
       ActiveSupport::SecurityUtils.secure_compare(password, expected[:password].to_s))
  end => '/sidekiq')

  get 'workroom' => 'pages#workroom'
  # A stable link to the newest .dmg, whose file name carries its version. 302, so browsers don't
  # cache the redirect past the next release.
  get 'workroom/download', to: redirect(status: 302) { WorkroomRelease.latest[:download_url] }

  # The Workroom docs (WorkroomDocs). Public, like /workroom. A page's `.md` URL is its Markdown.
  scope 'workroom/docs', controller: :workroom_docs do
    get 'llms.txt', action: :llms, format: false, as: :workroom_docs_llms
    get 'search.json', action: :search, format: false, as: :workroom_docs_search
    get 'images/*path', action: :image, format: false, as: :workroom_docs_image
    get '', action: :show, as: :workroom_docs
    get '*page', action: :show, as: :workroom_doc
  end

  if ENV.key?('WIP')
    resource :session, only: %i[new create destroy] do
      get :verify
      get 'verify/:token', to: 'sessions#create', as: :magic
    end
    resources :one_time_passcodes, only: :create

    resources :organisations, only: %i[index new create show edit update destroy] do
      resources :projects, only: %i[new create show edit update destroy] do
        # All of a project's cards in five columns, one per category (ADR 0004).
        get :overview, on: :member

        # Which workflows the project uses, each change a command (Projects::*). Removing one
        # previews where its cards land first.
        resources :workflows, only: %i[create destroy], controller: 'project_workflows' do
          member do
            get :removal
            patch :default
          end
        end
      end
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

    # Defines the root path route ("/")
    root 'home#show'
  else
    root 'pages#landing_page'
  end
end
