# frozen_string_literal: true

module Components
  # The Stages panel, shown while the workflow groups its statuses into stages.
  class Workflow::Editor::Stages < Workflow::Editor::Part
    prop :statuses, _Array(::Status)

    def view_template
      stages = @workflow.stages.to_a
      section(class: :@panel, id: 'stages', aria: { labelledby: 'stages-title' }) do
        panel_head('stages-title', 'Stages', <<~_.squish)
          A stage groups the statuses that sit side by side on the board under one heading. It
          is never a position: removing one leaves its statuses where they are.
        _
        ol(class: :@rows) do
          stages.each_with_index { |stage, index| render_row(stage, index, stages.size) }
        end
        command_form('add_stage', klass: :@add_form) do
          input(type: 'text', name: 'name', required: true, placeholder: 'New stage',
                class: :@input, aria: { label: 'New stage name' })
          button(type: 'submit', class: :@button) { 'Add stage' }
        end
      end
    end

    private

      def render_row(stage, index, size)
        li(class: :@row, id: "stage-#{stage.id}") do
          div(class: :@row_main) do
            command_form('rename_stage', klass: :@grow, stage_id: stage.id) do
              input(type: 'text', name: 'name', value: stage.name, required: true,
                    class: :@inline_input, aria: { label: 'Stage name' },
                    data: { autosubmit: true })
            end
            count = @statuses.count { it.stage_id == stage.id }
            span(class: :@count) { "#{count} #{'status'.pluralize(count)}" }
            div(class: :@tools) do
              command_form('move_stage', stage_id: stage.id, offset: -1) do
                icon_button("Move #{stage.name} up", :up, disabled: index.zero?)
              end
              command_form('move_stage', stage_id: stage.id, offset: 1) do
                icon_button("Move #{stage.name} down", :down, disabled: index == size - 1)
              end
              command_form('remove_stage', stage_id: stage.id) do
                icon_button("Remove #{stage.name} (its statuses stay)", :trash)
              end
            end
          end
        end
      end
  end
end
