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

      # Who manages the organisation's workflows: its admins, or every member. Only an admin may
      # change it, so anybody else sees it as it stands, switched off.
      def render_workflow_setting
        on = @organisation.members_manage_workflows?
        admin = @organisation.admin?(Current.user)
        section(id: 'workflows', class: :@setting, aria: { labelledby: 'workflows-title' }) do
          h2(id: 'workflows-title') { 'Workflows' }
          p do
            <<~TEXT.squish
              Admins change this organisation's workflows and choose who holds each workflow's
              roles. Turn this on to let every member do that too.
            TEXT
          end
          form(action: organisation_workflow_setting_path(@organisation), method: 'post') do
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
