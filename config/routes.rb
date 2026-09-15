# frozen_string_literal: true

Rails.application.routes.draw do
  if Rails.env.development?
    mount LetterThief::Engine => '/letter_thief'
    get 'demo' => 'demo#show', as: :demo
  end

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise
  # 500. Can be used by load balancers and uptime monitors to verify that the app is live.
  get 'up' => 'rails/health#show', as: :rails_health_check

  get 'workroom' => 'pages#workroom'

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
