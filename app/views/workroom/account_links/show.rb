# frozen_string_literal: true

module Views
  # The account-link step (design D9): says what is being linked and why, with a labelled code
  # field, and a way out that fits a GitHub sign-in (a different GitHub account, not a different
  # email).
  class Workroom::AccountLinks::Show < Application
    include Phlex::Rails::Helpers::FormWith
    include Phlex::Rails::Helpers::ButtonTo

    ERRORS = {
      'wrong' => "That code doesn't match the latest email.",
      'expired' => 'That code has expired.',
      'resend_limit' => 'Too many new codes. Wait a few minutes, then try again.'
    }.freeze

    prop :email, _Nilable(String)
    prop :login, _Nilable(String)
    prop :error, _Nilable(String), default: nil
    prop :sent, _Boolean, default: false

    def page_title = 'Link GitHub to your Codaset account · Codaset'

    def view_template
      h1 { 'Link GitHub to your Codaset account' }
      p do
        strong { @email }
        plain ' already has a Codaset account. Enter the code we emailed to link it to '
        strong { "@#{@login}" }
        plain '.'
      end

      form_with url: workroom_account_link_path do |form|
        label(for: 'code') { 'Email code' }
        form.text_field :code, id: 'code', required: true, autofocus: true,
                               autocomplete: 'one-time-code', inputmode: 'numeric',
                               pattern: '[0-9]*', maxlength: 6, **error_attributes
        small(id: 'code-error') { ERRORS[@error] } if ERRORS[@error]
        p(role: 'status') { 'New code sent.' } if @sent
        br
        form.submit 'Link account', data: { submitting: 'Linking…' }
      end

      p do
        button_to 'Send a new code', workroom_account_link_resend_path,
                  form: { data: { as: 'link' } }
        plain ' · '
        a(href: workroom_sign_in_path) { 'Use a different GitHub account' }
      end
    end

    private

      def error_attributes
        return {} if ERRORS[@error].nil?

        { aria: { invalid: 'true', describedby: 'code-error' } }
      end
  end
end
