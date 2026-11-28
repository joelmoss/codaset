# frozen_string_literal: true

module Components
  # What just happened to the card, with an Undo for a few seconds (ADR 0004). It stands in for
  # the toast a move, relocation, close or reopen would otherwise show, so the message appears
  # once.
  #
  # `undo` is what CardsController put in the flash: the message, and the fields Card::Undo takes
  # to run the opposite command. The form posts them back as they are; Card::Undo checks them
  # against the card as it is now, through the same rules, so a stale or edited form can do no
  # more than the person could do by hand.
  #
  # Rendered outside the page's <sync-stream>: the move it offers to undo signals that stream, and
  # the refetch that follows has no flash to render it from, so inside it the morph would remove
  # the bar the moment it appeared.
  #
  # A board's drop gets the bar as the answer to its write, `remote`, and shows it outside the
  # board's <sync-stream>; its Undo is then a sync write too, so the board stays where it is and
  # every open board refetches the card back. The board page renders the bar with no card, which
  # renders nothing but loads its stylesheet and script for the drops to come.
  class Card::UndoBar < Application
    include Phlex::Rails::Helpers::Routes

    register_element :card_undo

    # What Card::Undo takes, and so all CardsController#undo permits. A blank one is left out, which
    # Card::Undo reads as nil: for `project_id` and `moved_project_id`, no project.
    FIELDS = %w[action transition_id status_id reopen outcome_id project_id moved_project_id].freeze

    prop :card, _Nilable(::Card)
    prop :undo, Hash, default: -> { {} }
    prop :remote, _Boolean, default: false

    def view_template
      return if @card.nil?

      data = @remote ? { remote: true, undone: I18n.t('flash.cards.undone') } : {}
      card_undo(class: :@base, role: 'status', data:) do
        p(class: :@message) { @undo['message'] }
        form(action: undo_card_path(@card), method: 'post', class: :@form) do
          input(type: 'hidden', name: '_method', value: 'patch')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          FIELDS.each do |field|
            value = @undo[field]
            input(type: 'hidden', name: "undo[#{field}]", value: value.to_s) if value.to_s != ''
          end
          button(type: 'submit', class: :@button,
                 aria: { label: I18n.t('cards.panel.undo_label', message: @undo['message']) }) do
            I18n.t('cards.panel.undo')
          end
        end
        span(class: :@timer, data: { target: 'timer' }, aria: { hidden: true })
      end
    end
  end
end
