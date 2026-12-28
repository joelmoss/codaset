# frozen_string_literal: true

module Components
  # The form a saved card is edited with: the new card's panel (Components::Card::Composer), whose
  # styles and script it shares. Where the card is and who can have it are settled, so it names the
  # place rather than asking for it.
  class Card::Resource::Form < Card::Composer
    # Every field this form renders. The values are embedded as they were rendered, so the write
    # can tell an edit from an untouched field — see ControllerConcerns::FieldLevelWrites for why
    # that distinction is the whole point.
    # No `state`: this form does not render a position control, so there is no baseline for one.
    # Leaving it in would have `baseline_filtered` compare an Advance or Pause post against a
    # value this form never showed, and drop the write silently — see FieldLevelWrites.
    BASELINE_ATTRIBUTES = ::Card::EDITABLE_ATTRIBUTES

    private

      def form_url = view_context.card_path(@card)

      def render_head
        render_baseline
        div(class: :@head) do
          a(href: view_context.card_path(@card), class: :@back) do
            span(aria: { hidden: 'true' }) { '←' }
            span { @card.number || t('back') }
          end
          span(aria: { hidden: 'true' }) { '/' }
          h1(id: 'composer_title') { t('edit_title') }
          render_place_link
          render_expand
        end
      end

      # Rendered values, verbatim, under a key nothing permits — the controller reads it
      # out-of-band with `params.dig`, so it can never be assigned to the record by accident.
      #
      # The saved values, not the card's: after a refused save it holds the draft, which would then
      # look untouched and be dropped when it is sent again.
      #
      # `.to_s` on both sides of the comparison. A nil `assignee_id` has to render as "" because
      # that is what the select submits for "Unassigned"; rendering nil would make every unchanged
      # blank look like an edit and reintroduce the clobber it exists to stop.
      def render_baseline
        BASELINE_ATTRIBUTES.each do |attribute|
          input(type: 'hidden', name: "card[_baseline][#{attribute}]",
                value: @card.attribute_in_database(attribute).to_s)
        end
      end

      # A saved card changes project on the relocation page, through Card::Relocate: a project that
      # does not use the card's workflow means picking one of its workflows and a status there
      # (ADR 0004), which a select on this form could not ask.
      def render_place_link
        project = @card.project&.name || t('no_project_in', organisation: @card.organisation.name)
        p(class: :@place) do
          plain "#{t('in')} "
          strong { "#{project} · #{@card.workflow.name}" }
          whitespace
          a(href: view_context.relocation_card_path(@card), aria: { label: t('move_label') }) do
            t('move')
          end
        end
      end

      def render_properties
        div(class: :@properties) do
          render_type
          render_assignee
        end
      end

      # The dialog Delete opens is the page's (Views::Cards::Edit), since it has forms of its own.
      def render_foot
        div(class: :@foot) do
          button(type: 'button', command: 'show-modal', commandfor: 'delete-card',
                 class: :@delete, data: { variant: 'quiet' }) { t('delete') }
          a(href: view_context.card_path(@card),
            data: { variant_button: true, variant: 'quiet' }) { t('cancel') }
          button(type: 'submit', data: { target: 'submit' }) { t('save') }
        end
      end

      # The members of the card's organisation, which is fixed when it is created. A personal one
      # has exactly one, so its cards offer only their owner.
      def organisations = [@card.organisation]
      def place = @place ||= Place.new(organisation: @card.organisation, project: @card.project)
  end
end
