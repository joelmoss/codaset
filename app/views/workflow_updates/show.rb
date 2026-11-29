# frozen_string_literal: true

module Views
  # An update offered to a linked copy (ADR 0004): what changed in its source, as the source's own
  # history tells it, and where the copy's cards will be once it is accepted, drawn by the same
  # Workflow::Update that applies it. Accept posts the version previewed, so a source that moves on
  # meanwhile is refused rather than accepted unseen. Detach is the other way out.
  class WorkflowUpdates::Show < Application
    controller_variable :workflow, :source, :update, :changes, :manageable

    def page_title = "Update #{@workflow.name}"

    def view_template
      main(class: :@page) do
        a(href: view_context.workflow_path(@workflow), class: :@back) { "← #{@workflow.name}" }
        h1 { "Update to version #{@source.version}" }
        p(class: :@lede) do
          plain "#{@source.name}, from #{@source.organisation.name}, has changed since version " \
                "#{@workflow.source_version}, which #{@workflow.organisation.name} is on."
        end
        render_changes
        render Components::Workflow::SwitchPreview.new(
          plan: @update, from: @workflow, to: @source, from_label: 'Now',
          to_label: 'After the update'
        )
        render_actions
      end
    end

    private

      def render_changes
        section(class: :@changes, data: { changes: true }, aria: { labelledby: 'changes-title' }) do
          h2(id: 'changes-title', class: :@title) { 'What changed' }
          ol(class: :@list) do
            @changes.each do |event|
              li do
                # What changed, not who changed it: they are another organisation's people.
                span { event.description.upcase_first }
                time(datetime: event.created_at.iso8601, title: event.created_at.to_fs(:long)) do
                  "#{view_context.time_ago_in_words(event.created_at)} ago"
                end
              end
            end
          end
        end
      end

      def render_actions
        div(class: :@actions) do
          p(class: :@note) { t('workflows.update_read_only') } if !@manageable
          command_form('accept_update', data: { accept: true }, version: @source.version) do
            button(type: 'submit', disabled: !@manageable) { "Accept version #{@source.version}" }
          end
          command_form('detach', version: nil) do
            button(type: 'submit', data: { variant: 'quiet' }, disabled: !@manageable) do
              'Detach instead'
            end
          end
        end
      end

      def command_form(command, data: {}, **hidden, &)
        form(action: view_context.workflow_edits_path(@workflow), method: 'post', data:) do
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'command', value: command)
          hidden.compact.each { |name, value| input(type: 'hidden', name: name.to_s, value:) }
          yield
        end
      end

      def t(...) = I18n.t(...)
  end
end
