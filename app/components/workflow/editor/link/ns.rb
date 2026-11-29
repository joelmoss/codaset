# frozen_string_literal: true

module Components
  # A linked copy's banner (ADR 0004): where it came from, whether an update is waiting, and
  # Detach for someone who manages the organisation's workflows.
  class Workflow::Editor::Link < Workflow::Editor::Part
    prop :manageable, _Boolean

    DETACH_CONFIRM = 'Detach this workflow? It becomes yours to edit, and is no longer ' \
                     'offered updates. This cannot be undone.'

    def view_template
      source = @workflow.source
      section(class: :@link, data: { linked: true }, aria: { label: 'Linked copy' }) do
        div(class: :@link_text) do
          p(class: :@link_title) { title(source) }
          p(class: :@link_detail) { detail(source) }
        end
        div(class: :@link_actions) do
          if @workflow.update_offered?
            a(href: view_context.workflow_update_path(@workflow), class: :@link_update) do
              "Review version #{source.version}"
            end
          end
          render_detach if @manageable
        end
      end
    end

    private

      def title(source)
        return 'Linked to a workflow that no longer exists' if source.nil?

        "Linked to #{source.name} from #{source.organisation.name}"
      end

      def detail(source)
        locked = 'Only its colours and who holds each role are yours to change while it is linked.'
        if source.nil? || !source.offers_updates?
          "It works as it is, but won't be offered updates any more. #{locked}"
        elsif @workflow.update_offered?
          "#{source.name} has changed since version #{@workflow.source_version}. #{locked}"
        else
          "Up to date at version #{@workflow.source_version}. #{locked}"
        end
      end

      def render_detach
        command_form('detach', confirm: DETACH_CONFIRM) do
          button(type: 'submit', class: :@button, data: { variant: 'quiet' }) { 'Detach…' }
        end
      end
  end
end
