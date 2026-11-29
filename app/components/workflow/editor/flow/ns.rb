# frozen_string_literal: true

module Components
  # The Flow panel: the workflow's diagram (Workflow::Flow), described for its movement.
  class Workflow::Editor::Flow < Workflow::Editor::Part
    prop :statuses, _Array(::Status)
    prop :allowed, _Nilable(Hash)
    prop :open_counts, Hash

    def view_template
      layout = ::Workflow::FlowLayout.new(@statuses, allowed: @allowed)
      section(class: :@panel, id: 'flow', aria: { labelledby: 'flow-title' }) do
        panel_head('flow-title', 'Flow', description) do
          span(class: :@hint) { 'Hover a status to trace it. Click it to edit it.' }
        end
        render Components::Workflow::Flow.new(workflow: @workflow, layout:,
                                              open_counts: @open_counts)
      end
    end

    private

      def description
        if @workflow.restricted?
          <<~_.squish
            Every move this workflow allows. Movement is restricted, so a card can only go where
            an arrow leads.
          _
        else
          <<~_.squish
            The path Advance takes through this workflow. Movement is free, so a card can also go
            straight to any status.
          _
        end
      end
  end
end
