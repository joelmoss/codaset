# frozen_string_literal: true

module Views
  class Passwords::Edit < Application
    include Phlex::Rails::Helpers::FormWith
    include Phlex::Rails::Helpers::Flash

    def view_template
      h1 { 'Update your password' }

      form_with url: password_path(params[:token]), method: :put do |form|
        form.password_field :password,
                            required: true,
                            autocomplete: 'new-password',
                            placeholder: 'Enter new password',
                            maxlength: 72
        br

        form.password_field :password_confirmation,
                            required: true,
                            autocomplete: 'new-password',
                            placeholder: 'Repeat new password',
                            maxlength: 72
        br

        form.submit 'Save'
      end
    end
  end
end
