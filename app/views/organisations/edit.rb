# frozen_string_literal: true

module Views
  class Organisations::Edit < Application
    include Phlex::Rails::Helpers::FormWith

    controller_variable resource: :organisation

    def view_template
      main do
        h1 { 'Manage organisation' }

        section do
          h2 { 'Rename' }
          form_with model: @organisation do |form|
            if @organisation.errors.any?
              ul do
                @organisation.errors.full_messages.each { |msg| li { msg } }
              end
            end

            form.label :name
            form.text_field :name, required: true, autofocus: true

            hr

            form.submit 'Rename organisation'
          end
        end

        render_members if !@organisation.personal?
        render_workflow_setting

        section(class: :@danger) do
          h2 { 'Delete' }
          p do
            <<~_
              Deleting this organisation also deletes all of its projects and cards.
              This cannot be undone.
            _
          end
          render Components::ConfirmDelete.new([@organisation], label: 'Delete organisation')
        end
      end
    end

    private

      # Everyone in the organisation, and which of them are its admins (ADR 0004). An admin may
      # make any member an admin or stop them being one (Organisations::SetAdmin); everyone else
      # sees the list as it stands. A personal organisation has nobody else, so it shows none.
      #
      # The organisation must keep one admin, so the only admin's own button is disabled with why,
      # rather than offered and refused.
      def render_members
        memberships = @organisation.organisation_memberships.includes(:user)
                                   .order('users.email_address').references(:users).to_a
        admin = @organisation.admin?(Current.user)
        only_admin = memberships.one?(&:admin?)

        section(id: 'members', class: :@setting, aria: { labelledby: 'members-title' }) do
          h2(id: 'members-title') { 'Members' }
          p do
            <<~_.squish
              Admins manage this organisation's workflows and who holds their roles, and choose
              who else is an admin.
            _
          end
          ul(class: :@members) do
            memberships.each do |membership|
              render_member(membership, admin:, last: only_admin && membership.admin?)
            end
          end
        end
      end

      def render_member(membership, admin:, last:)
        user = membership.user
        you = user == Current.user
        li(class: :@member, data: { member: user.id }) do
          span(class: :@member_name) do
            plain user.email_address
            span(class: :@you) { ' (you)' } if you
          end
          span(class: :@admin_tag) { 'Admin' } if membership.admin?
          render_admin_button(membership, last:) if admin
        end
      end

      def render_admin_button(membership, last:)
        hint = "member-#{membership.user_id}-hint"
        form(action: view_context.organisation_member_path(@organisation, membership.user_id),
             method: 'post', class: :@member_form) do
          input(type: 'hidden', name: '_method', value: 'patch')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'admin', value: membership.admin? ? '0' : '1')
          button(type: 'submit', data: { variant: 'quiet' }, disabled: last,
                 aria: { describedby: last ? hint : nil }) do
            membership.admin? ? 'Remove admin' : 'Make admin'
          end
        end
        return if !last

        # Only an admin sees the buttons, so the only admin's row is always the viewer's own.
        p(id: hint, class: :@member_hint) { I18n.t('commands.refused.last_admin') }
      end

      # Who manages the organisation's workflows: its admins, or every member. Only an admin may
      # change it, so anybody else sees it as it stands, switched off.
      def render_workflow_setting
        on = @organisation.members_manage_workflows?
        admin = @organisation.admin?(Current.user)
        section(id: 'workflows', class: :@setting, aria: { labelledby: 'workflows-title' }) do
          h2(id: 'workflows-title') { 'Workflows' }
          p do
            <<~_.squish
              Admins change this organisation's workflows and choose who holds each workflow's
              roles. Turn this on to let every member do that too.
            _
          end
          form(action: view_context.organisation_workflow_setting_path(@organisation),
               method: 'post') do
            input(type: 'hidden', name: '_method', value: 'patch')
            input(type: 'hidden', name: 'authenticity_token',
                  value: view_context.form_authenticity_token)
            input(type: 'hidden', name: 'members_manage_workflows', value: on ? '0' : '1')
            button(type: 'submit', class: :@switch, role: 'switch', disabled: !admin,
                   aria: { checked: on.to_s, describedby: admin ? nil : 'workflows-admin-only' }) do
              span(class: :@track)
              plain 'Every member can manage workflows'
            end
          end
          if !admin
            p(id: 'workflows-admin-only', class: :@hint) { 'Only an admin can change this.' }
          end
        end
      end
  end
end
