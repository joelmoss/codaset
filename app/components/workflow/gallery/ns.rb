# frozen_string_literal: true

module Components
  # Workflows to pick one of, as radio cards: the prototype's template gallery. Each card shows the
  # workflow's name, a line about it and a strip of its statuses in their colours, so the choice is
  # made by what the workflow looks like rather than by name alone. A plain radio group, so it
  # works without script and the arrow keys move through it.
  #
  # `options` are `[value, workflow, blurb]`; `checked` is the value picked to begin with.
  class Workflow::Gallery < Application
    STRIP = 8

    prop :name, String
    prop :options, _Array(_Tuple(String, ::Workflow, _Nilable(String)))
    prop :checked, _Nilable(String), default: nil
    prop :label, String

    def view_template
      div(class: :@grid, role: 'radiogroup', aria: { label: @label }) do
        @options.each { |value, workflow, blurb| render_option(value, workflow, blurb) }
      end
    end

    private

      def render_option(value, workflow, blurb)
        label(class: :@option, data: { gallery_option: true }) do
          input(type: 'radio', name: @name, value:, checked: value == @checked, required: true,
                class: :@radio)
          span(class: :@head) do
            span(class: :@name, data: { gallery_name: true }) { workflow.name }
            span(class: :@owner) { workflow.organisation.name } if !workflow.organisation.codaset?
          end
          span(class: :@blurb) { blurb } if blurb
          render_strip(workflow)
        end
      end

      # The chips show the first few statuses and a count of the rest, so they are hidden from
      # screen readers, which read every status from text of their own instead. Text, not an
      # `aria-label` on the strip: a span may not be named, so a label there is not reliably read.
      # In the <label>, it is part of the radio's name, as the visible chips are for everyone else.
      def render_strip(workflow)
        statuses = workflow.statuses.select { it.archived_at.nil? }.sort_by { [it.position, it.id] }
        span(class: :@visually_hidden) { "Statuses: #{statuses.map(&:name).join(', ')}" }
        span(class: :@strip) do
          statuses.first(STRIP).each do |status|
            span(class: :@chip, data: { colour: status.colour }, aria: { hidden: 'true' }) do
              status.name
            end
          end
          if statuses.size > STRIP
            span(class: :@chip, data: { colour: 'grey' }, aria: { hidden: 'true' }) do
              "+#{statuses.size - STRIP}"
            end
          end
        end
      end
  end
end
