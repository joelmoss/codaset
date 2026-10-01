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

  # The Workroom credential broker (joelmoss/workroom#250). Outside the WIP gate: these answer in
  # production. The /workroom pages use Codaset's session cookie; /broker is machine-only, signed
  # with each Mac's or agent's own key.
  get 'install/:owner' => 'pages#install', as: :workroom_install

  scope 'workroom', module: :workroom, as: :workroom do
    get 'account' => 'account#show'
    delete 'account/devices/:id' => 'account#remove_device', as: :account_device
    post 'account/check' => 'account#check', as: :account_check
    delete 'session' => 'account#sign_out', as: :session

    get 'sign-in' => 'sign_ins#new', as: :sign_in
    get 'sign-in/callback' => 'sign_ins#callback', as: :sign_in_callback
    get 'sign-in/result' => 'sign_ins#result', as: :sign_in_result
    get 'sign-in/link' => 'account_links#show', as: :account_link
    post 'sign-in/link' => 'account_links#create'
    post 'sign-in/link/resend' => 'account_links#resend', as: :account_link_resend
    get 'sign-in/:id' => 'sign_ins#show', as: :sign_in_outcome
  end

  namespace :broker, defaults: { format: :json } do
    post 'devices' => 'devices#create'
    post 'sign-in-attempts/:id/complete' => 'devices#complete', as: :sign_in_attempt_complete
    post 'grants' => 'grants#create'
    delete 'grants/:id' => 'grants#destroy', as: :grant
    get 'install-status' => 'grants#install_status'
    post 'base-clone-tokens' => 'grants#base_clone_token'
    post 'enrolments' => 'agents#enrol'
    post 'tokens' => 'agents#token'
  end

  if ENV.key?('WIP')
    resource :session, only: %i[new create destroy] do
      get :verify
      get 'verify/:token', to: 'sessions#create', as: :magic
    end
    resources :one_time_passcodes, only: :create

    resources :organisations, only: %i[index new create show edit update destroy] do
      resources :projects, only: %i[new create show edit update destroy] do
        # A project owns its workflow. No `show` — `edit` is the management page, and `destroy`
        # drains the pipeline's cards to triage and archives it rather than deleting the row.
        resources :pipelines, only: %i[index new create edit update destroy]
      end
    end

    resources :cards

    # Defines the root path route ("/")
    root 'home#show'
  else
    root 'pages#landing_page'
  end
end
