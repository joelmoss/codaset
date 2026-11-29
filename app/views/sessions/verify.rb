# frozen_string_literal: true

module Views
  class Sessions::Verify < Application
    include Phlex::Rails::Helpers::FormWith
    include Phlex::Rails::Helpers::ButtonTo

    def view_template
      h1 { 'Check your email' }

      if one_time_passcode
        p do
          plain 'Enter the code we sent to '
          strong { one_time_passcode.email_address }
          plain '.'
        end
      end

      form_with url: view_context.session_path do |form|
        form.text_field :code,
                        required: true,
                        autofocus: true,
                        autocomplete: 'one-time-code',
                        inputmode: 'numeric',
                        pattern: '[0-9]*',
                        maxlength: 6,
                        placeholder: '123456'

        br

        form.submit 'Sign in'
      end

      if one_time_passcode
        br

        button_to 'Resend code', view_context.one_time_passcodes_path,
                  params: { email_address: one_time_passcode.email_address },
                  form: { data: { as: 'link' } }
        plain ' or '
        a(href: view_context.new_session_url) { 'use a different email' }
      else
        a(href: view_context.new_session_url) { 'Use a different email' }
      end

      render_dev_otp_reveal
    end

    private

      def one_time_passcode
        return @one_time_passcode if defined?(@one_time_passcode)

        @one_time_passcode = OneTimePasscode.find_by(id: controller.session[:pending_otp_id])
      end

      def render_dev_otp_reveal
        return if !Rails.env.development?

        code = controller.flash[:dev_otp_code]
        return if code.blank?

        div(data: { dev_otp_code: code }, hidden: true)
      end
  end
end
