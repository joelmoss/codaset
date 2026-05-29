# frozen_string_literal: true

module Views
  class Sessions::Verify < Application
    include Phlex::Rails::Helpers::FormWith
    include Phlex::Rails::Helpers::LinkTo

    def view_template
      main do
        h1 { 'Check your email' }

        if one_time_passcode
          p do
            plain 'Enter the code we sent to '
            strong { one_time_passcode.email_address }
            plain '.'
          end
        end

        form_with url: session_path do |form|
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

          form_with url: one_time_passcodes_path do |form|
            form.hidden_field :email_address, value: one_time_passcode.email_address
            form.submit 'Resend code'
          end
        end

        br
        link_to 'Use a different email', new_session_path

        render_dev_otp_reveal
      end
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
