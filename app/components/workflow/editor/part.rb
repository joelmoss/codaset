# frozen_string_literal: true

module Components
  # What every part of the workflow editor shares: the form that posts one command, the icon
  # buttons, a panel's heading, and the editor's one stylesheet.
  #
  # The parts share Workflow::Editor's ns.module.css rather than each having its own, because their
  # rules reach across one another — the read-only fieldset hides every panel's add form and tools,
  # a linked copy's locks every locked form — and a CSS module's class names only match within the
  # file that defines them.
  class Workflow::Editor::Part < Application
    prop :workflow, ::Workflow

    ICONS = {
      up: 'M4 10l4-4 4 4', down: 'M4 6l4 4 4-4',
      trash: 'M3 4.5h10M6.5 4.5V3h3v1.5M4.5 4.5l.6 8.5h5.8l.6-8.5'
    }.freeze

    def self.css_module_path = Workflow::Editor.css_module_path

    private

      # One command, posted by name with its fixed parameters as hidden fields. `data-edit` is
      # what show.js submits in the background, asking first when given a `confirm` question.
      def command_form(command, klass: nil, confirm: nil, **hidden, &)
        form(action: view_context.workflow_edits_path(@workflow), method: 'post', class: klass,
             data: { edit: command, confirm: }) do
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'command', value: command)
          hidden.each { |name, value| input(type: 'hidden', name: name.to_s, value:) }
          if locked?(command)
            fieldset(class: :@locked, disabled: true, &)
          else
            yield
          end
        end
      end

      # What a linked copy may still change is the command's to say (ADR 0004): what is naturally
      # per organisation, and the link itself. Every other form is locked, by the same means as the
      # read-only editor.
      def locked?(command)
        @workflow.linked? && !WorkflowEditsController.command(command).allowed_on_linked_copy?
      end

      def panel_head(id, title, description, &)
        div(class: :@panel_head) do
          div do
            h2(id:) { title }
            p { description }
          end
          div(class: :@panel_tools, &) if block_given?
        end
      end

      def icon_button(label, icon, disabled: false, **)
        button(type: 'submit', class: :@icon_button, aria: { label: }, title: label,
               disabled:, **) { icon_svg(icon) }
      end

      def icon_svg(name)
        svg(viewBox: '0 0 16 16', width: 16, height: 16, fill: 'none', stroke: 'currentColor',
            stroke_width: 1.6, aria: { hidden: 'true' }) do |s|
          s.path(d: ICONS.fetch(name), stroke_linecap: 'round', stroke_linejoin: 'round')
        end
      end

      def t(...) = I18n.t(...)
  end
end
