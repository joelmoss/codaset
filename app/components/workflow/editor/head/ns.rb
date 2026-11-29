# frozen_string_literal: true

module Components
  # The editor's head: the workflow's name, the projects using it, and who may make a linked copy.
  class Workflow::Editor::Head < Workflow::Editor::Part
    prop :projects, _Array(::Project)

    SHARING = { 'private' => 'Private to this organisation',
                'organisations' => "Shared with its members' organisations",
                'public' => 'Public, in the gallery' }.freeze

    def view_template
      header(class: :@head) do
        command_form('rename_workflow', klass: :@name_form) do
          input(type: 'text', name: 'name', value: @workflow.name, required: true,
                class: :@workflow_name, aria: { label: 'Workflow name' },
                data: { autosubmit: true })
        end
        p(class: :@used_by) { render_used_by }
        render_sharing if !@workflow.linked?
      end
    end

    private

      def render_used_by
        return plain('Not used by a project yet.') if @projects.empty?

        plain 'Used by '
        @projects.each_with_index do |project, index|
          plain(index == @projects.size - 1 ? ' and ' : ', ') if index.positive?
          a(href: view_context.cards_path(project_id: project.id)) { project.name }
        end
        plain '. Changes apply to all of them at once.'
      end

      # Who may make a linked copy (ADR 0004). Not shown on a linked copy, which may not set it.
      def render_sharing
        command_form('set_sharing', klass: :@sharing) do
          label(for: 'workflow-sharing', class: :@sharing_label) { 'Sharing' }
          select(id: 'workflow-sharing', name: 'sharing', class: :@inline_select,
                 data: { autosubmit: true }) do
            SHARING.each do |value, text|
              option(value:, selected: @workflow.sharing == value) { text }
            end
          end
        end
      end
  end
end
