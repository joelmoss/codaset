# frozen_string_literal: true

module Views
  class Sessions::New < Application
    include Phlex::Rails::Helpers::FormWith
    include Phlex::Rails::Helpers::EmailField
    include Phlex::Rails::Helpers::PasswordField
    include Phlex::Rails::Helpers::LinkTo

    def view_template
      main class: 'container' do
        form_with url: session_path do |form|
          whitespace
          form.email_field :email_address,
                           required: true,
                           autofocus: true,
                           autocomplete: 'username',
                           placeholder: 'Enter your email address',
                           value: params[:email_address]

          br

          form.password_field :password,
                              required: true,
                              autocomplete: 'current-password',
                              placeholder: 'Enter your password',
                              maxlength: 72

          br

          plain form.submit 'Sign in'
        end

        br
        link_to 'Forgot password?', new_password_path
      end
    end
  end
end
