# frozen_string_literal: true

module Views
  class Passwords::New < Application
    include Phlex::Rails::Helpers::FormWith
    include Phlex::Rails::Helpers::Flash

    def view_template
      h1 { 'Forgot your password?' }

      form_with url: passwords_path do |form|
        form.email_field :email_address,
                         required: true,
                         autofocus: true,
                         autocomplete: 'username',
                         placeholder: 'Enter your email address',
                         value: params[:email_address]
        br

        form.submit 'Email reset instructions'
      end
    end
  end
end
