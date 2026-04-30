# frozen_string_literal: true

module Views
  class Sessions::New < Application
    include Phlex::Rails::Helpers::FormWith
    include Phlex::Rails::Helpers::EmailField

    def view_template
      main do
        h1 { 'Sign in' }
        p { "We'll email you a sign-in code." }

        form_with url: one_time_passcodes_path do |form|
          whitespace
          form.email_field :email_address,
                           required: true,
                           autofocus: true,
                           autocomplete: 'username',
                           placeholder: 'Enter your email address',
                           value: params[:email_address]

          br

          plain form.submit 'Email me a code'
        end
      end
    end
  end
end
