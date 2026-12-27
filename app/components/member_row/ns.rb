# frozen_string_literal: true

module Components
  # Somebody in a settings page's list of people: who they are, what they are an admin of, and for
  # those who may, the button that makes them an admin or stops them being one.
  class MemberRow < Application
    prop :user, ::User
    prop :tags, _Array(String)
    # Where the button posts, and what it does. Without a path there is no button.
    prop :path, _Nilable(String), default: nil
    prop :admin, _Boolean, default: false
    # Why the button is disabled, when it is.
    prop :disabled_reason, _Nilable(String), default: nil

    def view_template
      li(data: { member: @user.id }) do
        render Components::Card::Person.new(user: @user, compact: true)
        span(class: :@name) do
          plain @user.email_address
          span(class: :@you) { ' (you)' } if @user == Current.user
        end
        @tags.each { |tag| span(data: { tag: true }) { tag } }
        render_button if @path
      end
    end

    private

      def render_button
        hint = "member-#{@user.id}-hint" if @disabled_reason
        form(action: @path, method: 'post', class: :@form) do
          input(type: 'hidden', name: '_method', value: 'patch')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'admin', value: @admin ? '0' : '1')
          button(type: 'submit', data: { variant: 'quiet' }, disabled: !@disabled_reason.nil?,
                 aria: { describedby: hint }) { @admin ? 'Remove admin' : 'Make admin' }
        end
        p(id: hint, class: :@hint) { @disabled_reason } if hint
      end
  end
end
