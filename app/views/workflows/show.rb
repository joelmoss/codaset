# frozen_string_literal: true

module Views
  # The workflow editor's page: a breadcrumb, the notice line show.js reports refusals and warnings
  # in, and the editor itself (Components::Workflow::Editor).
  #
  # The editor sits inside <sync-stream>, so an edit by anyone, here or elsewhere, refreshes it in
  # place.
  class Workflows::Show < Application
    controller_variable :workflow, :statuses, :outcomes, :card_counts, :open_counts,
                        :outcome_counts, :projects, :events, :allowed, :roles, :admitted,
                        :manageable, :members, :holders

    def page_title = "#{@workflow.name} · Workflow"

    def view_template
      return render_editor if controller.sync_fragment?

      main(class: :@page) do
        nav(class: :@crumbs, aria: { label: 'Breadcrumb' }) do
          a(href: view_context.workflows_path) { 'Workflows' }
        end
        workflow_editor(class: :@editor_root,
                        data: { failed: I18n.t('workflows.editor.failed'),
                                offline: I18n.t('workflows.editor.offline') }) do
          p(class: :@notice, role: 'status', aria: { live: 'polite' }, data: { notice: true },
            hidden: true)
          render_editor
        end
      end
    end

    register_element :workflow_editor

    private

      def render_editor
        render Components::Sync::Stream.new(subscription: { channel: 'Sync::BoardChannel' },
                                            heads: controller.sync_heads) do
          render Components::Workflow::Editor.new(
            workflow: @workflow, statuses: @statuses, outcomes: @outcomes, roles: @roles,
            projects: @projects, events: @events, members: @members, card_counts: @card_counts,
            open_counts: @open_counts, outcome_counts: @outcome_counts, allowed: @allowed,
            admitted: @admitted, holders: @holders, manageable: @manageable
          )
        end
      end
  end
end
