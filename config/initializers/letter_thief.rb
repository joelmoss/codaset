# frozen_string_literal: true

if Rails.env.development?
  ActiveSupport.on_load(:action_mailer) do
    ActionMailer::Base.register_observer(LetterThief::Observer)
  end
end
