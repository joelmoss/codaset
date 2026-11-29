# frozen_string_literal: true

module Components
  # The History panel: every change to the workflow, newest first, with who made it.
  class Workflow::Editor::History < Workflow::Editor::Part
    prop :events, _Array(::WorkflowEvent)

    def view_template
      section(class: :@panel, id: 'history', aria: { labelledby: 'history-title' },
              data: { history: true }) do
        panel_head('history-title', 'History', 'Every change to this workflow, newest first.')
        if @events.empty?
          p(class: :@empty) { 'No changes yet.' }
        else
          ol(class: :@history) { @events.each { render_event(it) } }
        end
      end
    end

    private

      def render_event(event)
        li(id: "event-#{event.id}") do
          span do
            strong { event.actor&.email_address || 'Codaset' }
            plain " #{event.description}"
          end
          time(datetime: event.created_at.iso8601, title: event.created_at.to_fs(:long)) do
            "#{view_context.time_ago_in_words(event.created_at)} ago"
          end
        end
      end
  end
end
