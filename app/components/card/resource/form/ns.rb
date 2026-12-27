# frozen_string_literal: true

module Components
  # The form a saved card is edited with. A new one has a form of its own (Components::Card::Composer).
  class Card::Resource::Form < Application
    include Phlex::Rails::Helpers::FormWith

    prop :card, ::Card, :positional

    # Every field this form renders. The values are embedded as they were rendered, so the write
    # can tell an edit from an untouched field — see ControllerConcerns::FieldLevelWrites for why
    # that distinction is the whole point.
    # No `state`: this form does not render a position control, so there is no baseline for one.
    # Leaving it in would have `baseline_filtered` compare an Advance or Pause post against a
    # value this form never showed, and drop the write silently — see FieldLevelWrites.
    BASELINE_ATTRIBUTES = ::Card::EDITABLE_ATTRIBUTES

    def view_template
      form_with model: @card, url: view_context.card_path(@card) do |form|
        render_baseline
        if @card.errors.any?
          ul do
            @card.errors.full_messages.each { |msg| li { msg } }
          end
        end

        form.label :title
        form.text_field :title, required: true, autofocus: true

        form.label :type
        form.select :type, ::Card.types.keys, { prompt: 'Select a type' },
                    { required: true }

        form.label :description
        div(class: :@description) do
          render Components::MarkdownEditor.new(
            id: 'card_description', name: 'card[description]', value: @card.description,
            placeholder: I18n.t('cards.composer.description_placeholder')
          )
        end

        # Disabled because Card fixes the organisation at creation. A disabled select submits
        # nothing, so an edit never carries the value at all — the model validation is there for
        # hand-crafted posts, not for this form. It is the only control here that is ever disabled.
        form.label :organisation_id, 'Organisation'
        form.collection_select :organisation_id, [@card.organisation], :id, :name, {},
                               { disabled: true }

        render_project_link

        form.label :assignee_id, 'Assignee'
        form.select :assignee_id, assignee_options, { include_blank: 'Unassigned' }

        hr

        form.submit
      end
    end

    private

      # Rendered values, verbatim, under a key nothing permits — the controller reads it
      # out-of-band with `params.dig`, so it can never be assigned to the record by accident.
      #
      # `.to_s` on both sides of the comparison. A nil `assignee_id` has to render as "" because
      # that is what the select submits for "Unassigned"; rendering nil would make every unchanged
      # blank look like an edit and reintroduce the clobber it exists to stop.
      def render_baseline
        BASELINE_ATTRIBUTES.each do |attribute|
          input(type: 'hidden', name: "card[_baseline][#{attribute}]",
                value: @card.public_send(attribute).to_s)
        end
      end

      # A saved card changes project on the relocation page, through Card::Relocate: a project that
      # does not use the card's workflow means picking one of its workflows and a status there
      # (ADR 0004), which a select on this form could not ask.
      def render_project_link
        p(class: :@project) do
          span(class: :@project_label) { 'Project' }
          plain @card.project&.name || 'No project'
          plain ' · '
          a(href: view_context.relocation_card_path(@card)) do
            'Move to another project or workflow'
          end
        end
      end

      # The members of the card's organisation. A personal one has exactly one, so its cards offer
      # only their owner.
      def assignee_options
        @card.organisation.members.order(:email_address).pluck(:email_address, :id)
      end
  end
end
