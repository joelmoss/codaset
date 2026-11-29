# frozen_string_literal: true

module Views
  # Before a workflow is archived, where every card on it lands, in every project using it and
  # none (ADR 0004). Each project using it uses the replacement instead; picking another redraws
  # the preview, and confirming posts the replacement it was drawn for.
  class WorkflowArchives::New < Application
    controller_variable :workflow
    controller_variable replacements: { allow_undefined: true },
                        replacement: { allow_undefined: true },
                        plan: { allow_undefined: true }, projects: { allow_undefined: true }

    def view_template
      main(class: :@page) do
        a(href: view_context.workflow_path(@workflow), class: :@back) { "← #{@workflow.name}" }
        h1 { "Archive #{@workflow.name}?" }

        if @replacement.nil?
          p { "#{@workflow.name} is the only workflow left, so it cannot be archived." }
          return
        end

        p(class: :@hint) { usage }
        render_picker
        render Components::Workflow::SwitchPreview.new(plan: @plan, from: @workflow,
                                                       to: @replacement)
        render_confirm
      end
    end

    private

      def usage
        return 'No project uses it.' if @projects.empty?

        "Used by #{@projects.map(&:name).to_sentence}, which will use the replacement instead."
      end

      def render_picker
        form(action: view_context.new_workflow_archive_path(@workflow), method: 'get',
             class: :@picker, data: { autosubmit_choice: true }) do
          label(for: 'replacement') { 'Move its cards to' }
          select(id: 'replacement', name: 'replacement_id') do
            @replacements.each do |workflow|
              option(value: workflow.id, selected: workflow == @replacement) { workflow.name }
            end
          end
          button(type: 'submit', data: { variant: 'quiet' }) { 'Preview' }
        end
      end

      def render_confirm
        form(action: view_context.workflow_archive_path(@workflow), method: 'post',
             class: :@confirm) do
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'replacement_id', value: @replacement.id)
          if @workflow.organisation_default?
            p { "#{@replacement.name} becomes the default for cards with no project." }
          end
          button(type: 'submit', data: { variant: 'danger' }) do
            count = @plan.count
            if count.zero?
              "Archive #{@workflow.name}"
            else
              "Move #{count} #{count == 1 ? 'card' : 'cards'} and archive #{@workflow.name}"
            end
          end
        end
      end
  end
end
