# frozen_string_literal: true

module Views
  # Moving a card to another project or workflow (ADR 0004), with a preview of where it lands
  # before anything moves. Changing the project or workflow resubmits this page as a GET, so the
  # statuses offered and the one preselected — the card's own when the workflow is unchanged, else
  # the first of its category (Workflow#status_matching) — are always the server's answer. The move
  # itself is Card::Relocate.
  class Cards::Relocation < Application
    controller_variable resource: :card
    controller_variable :destination_projects, :destination, :workflows, :workflow, :statuses,
                        :preselected

    def view_template
      main(class: :@page) do
        a(href: view_context.card_path(@card), class: :@back) { "← #{@card.title}" }
        h1 { 'Move to another project or workflow' }
        p(class: :@lede) do
          plain 'Now in '
          strong { @card.project&.name || 'no project' }
          plain ', on '
          strong { @card.workflow.name }
          plain ', in '
          span(class: :@badge, data: { colour: @card.status_colour }) { @card.status_label }
          plain '.'
        end

        render_choice
        render_preview
      end
    end

    private

      # Moving the card to the place it already is changes nothing.
      def unchanged? = @destination == @card.project && @preselected&.id == @card.current_state

      # The project and workflow pickers. A GET to this page: picking either redraws the statuses.
      def render_choice
        form(action: view_context.relocation_card_path(@card), method: 'get', class: :@choice,
             data: { relocation_choice: true }) do
          label(for: 'relocation-project') { 'Project' }
          select(id: 'relocation-project', name: 'project_id') do
            option(value: '', selected: @destination.nil?) { 'No project' }
            @destination_projects.each do |project|
              option(value: project.id, selected: project == @destination) { project.name }
            end
          end

          label(for: 'relocation-workflow') { 'Workflow' }
          select(id: 'relocation-workflow', name: 'workflow_id') do
            @workflows.each do |workflow|
              option(value: workflow.id, selected: workflow == @workflow) { workflow.name }
            end
          end

          button(type: 'submit', data: { variant: 'quiet' }) { 'Show statuses' }
        end
      end

      # Where it lands, and the move. The status select is preselected; the line above it says
      # what will change before the person commits.
      def render_preview
        form(action: view_context.relocate_card_path(@card), method: 'post', class: :@preview,
             data: { relocation_preview: true, current_status: @card.current_state,
                     same_project: (@destination == @card.project).to_s }) do
          input(type: 'hidden', name: '_method', value: 'patch')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'project_id', value: @destination&.id.to_s)

          label(for: 'relocation-status') { "Status in #{@workflow.name}" }
          select(id: 'relocation-status', name: 'status_id') do
            @statuses.each do |status|
              option(value: status.id, selected: status == @preselected,
                     data: { label: status.label, colour: status.colour }) do
                "#{status.label} (#{Status.human_category(status.category)})"
              end
            end
          end

          # Polite and atomic: relocation.js rewrites the destination badge when the status changes,
          # and the whole line is read once. Server-rendered for the preselected status, so it is
          # right without the script too.
          p(class: :@summary, data: { relocation_summary: true },
            aria: { live: 'polite', atomic: 'true' }) do
            span(class: :@badge, data: { colour: @card.status_colour }) { @card.status_label }
            span(class: :@arrow, aria: { label: 'to' }) { '→' }
            span(class: :@badge, data: { colour: @preselected&.colour, relocation_to: true }) do
              @preselected&.label
            end
            plain " in #{@destination&.name || 'no project'}, on #{@workflow.name}"
          end

          p(id: 'relocation-unchanged', class: :@hint, hidden: !unchanged?) do
            'This is where the card is now. Choose a different project, workflow or status to ' \
              'move it.'
          end
          div(class: :@actions) do
            # aria-disabled, not disabled: the button stays focusable and its reason is read out.
            # relocation.js holds the submit back and lifts it once the status changes. Without
            # the script the submit goes through and Card::Relocate refuses it.
            button(type: 'submit', aria: { disabled: ('true' if unchanged?),
                                           describedby: ('relocation-unchanged' if unchanged?) }) do
              'Move card'
            end
            a(href: view_context.card_path(@card),
              data: { variant_button: true, variant: 'quiet' }) do
              'Cancel'
            end
          end
        end
      end
  end
end
