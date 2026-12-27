# frozen_string_literal: true

module Views
  # Before a project stops using a workflow, where each of its cards on it lands (ADR 0004). The
  # replacement can be any live workflow of the organisation; one the project does not use yet is
  # added, and replaces the default if the workflow going is the default. Picking another redraws
  # the preview; confirming posts the replacement it was drawn for.
  class ProjectWorkflows::Removal < Application
    controller_variable :organisation, :project, :workflow, :replacements, :replacement, :plan

    def view_template
      main(class: :@page) do
        back = view_context.settings_organisation_project_path(@organisation, @project, 'workflows')
        a(href: back, class: :@back) { "← #{@project.name}" }
        h1 { "Stop using #{@workflow.name} in #{@project.name}?" }

        if @replacement.nil?
          p { 'There is no other workflow in this organisation for its cards to move to.' }
          return
        end

        render_replacement_picker
        render Components::Workflow::SwitchPreview.new(plan: @plan, from: @workflow,
                                                       to: @replacement)
        render_confirm
      end
    end

    private

      def render_replacement_picker
        action = view_context.removal_organisation_project_workflow_path(@organisation, @project,
                                                                         @workflow)
        form(action:,
             method: 'get', class: :@picker, data: { autosubmit_choice: true }) do
          label(for: 'replacement') { 'Move its cards to' }
          select(id: 'replacement', name: 'replacement_id') do
            @replacements.each do |workflow|
              option(value: workflow.id, selected: workflow == @replacement) do
                @project.uses?(workflow) ? workflow.name : "#{workflow.name} (start using it)"
              end
            end
          end
          button(type: 'submit', data: { variant: 'quiet' }) { 'Preview' }
        end
      end

      def render_confirm
        action = view_context.organisation_project_workflow_path(@organisation, @project, @workflow)
        form(action:, method: 'post', class: :@confirm) do
          input(type: 'hidden', name: '_method', value: 'delete')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'replacement_id', value: @replacement.id)
          if @workflow.id == @project.default_workflow_id
            p { "#{@replacement.name} becomes the default for new cards." }
          end
          button(type: 'submit', data: { variant: 'danger' }) do
            count = @plan.count
            if count.zero?
              "Stop using #{@workflow.name}"
            else
              "Move #{count} #{count == 1 ? 'card' : 'cards'} and stop using #{@workflow.name}"
            end
          end
        end
      end
  end
end
