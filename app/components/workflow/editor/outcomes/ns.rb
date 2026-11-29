# frozen_string_literal: true

module Components
  # The Outcomes panel: the reasons a card can be closed for, each a success or not.
  class Workflow::Editor::Outcomes < Workflow::Editor::Part
    prop :outcomes, _Array(::Outcome)
    prop :outcome_counts, Hash

    def view_template
      section(class: :@panel, id: 'outcomes', aria: { labelledby: 'outcomes-title' }) do
        panel_head('outcomes-title', 'Outcomes', <<~_.squish)
          The reasons a card can be closed for. Closing is separate from status, so a closed card
          keeps its place and reopening restores it.
        _
        ol(class: :@rows) do
          @outcomes.each { render_row(it) }
        end
        command_form('add_outcome', klass: :@add_form) do
          input(type: 'text', name: 'name', required: true, placeholder: 'New outcome',
                class: :@input, aria: { label: 'New outcome name' })
          button(type: 'submit', class: :@button) { 'Add outcome' }
        end
      end
    end

    private

      def render_row(outcome)
        count = @outcome_counts.fetch(outcome.id, 0)
        li(class: :@row, id: "outcome-#{outcome.id}") do
          div(class: :@row_main) do
            command_form('rename_outcome', klass: :@grow, outcome_id: outcome.id) do
              input(type: 'text', name: 'name', value: outcome.name, required: true,
                    class: :@inline_input, aria: { label: 'Outcome name' },
                    data: { autosubmit: true })
            end
            div(class: :@segmented, role: 'group', aria: { label: "#{outcome.name} counts as" }) do
              [[true, 'Success'], [false, 'Not a success']].each do |value, text|
                command_form('set_outcome_success', outcome_id: outcome.id,
                                                    success: value ? '1' : '0') do
                  button(type: 'submit', aria: { pressed: (outcome.success? == value).to_s }) do
                    text
                  end
                end
              end
            end
            span(class: :@count) { "#{count} #{'card'.pluralize(count)}" }
            div(class: :@tools) do
              command_form('remove_outcome', outcome_id: outcome.id) do
                icon_button("Remove #{outcome.name}", :trash, disabled: @outcomes.one?)
              end
            end
          end
        end
      end
  end
end
