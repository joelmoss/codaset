# frozen_string_literal: true

module Components
  # What just happened to the card, with an Undo for a few seconds (ADR 0004). It stands in for
  # the toast a move, relocation, close, reopen or change of parent would otherwise show, so the
  # message appears once.
  #
  # `token` is what Card::Undo takes to run the opposite command (Card::UndoToken), and `message`
  # what just happened. The form posts the token back as it is; Card::Undo checks it against the
  # card as it is now, through the same rules, so a stale or edited form can do no more than the
  # person could do by hand.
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
    register_element :card_undo

    prop :card, _Nilable(::Card)
    prop :token, _Nilable(::Card::UndoToken), default: nil
    prop :message, _Nilable(String), default: nil
    prop :remote, _Boolean, default: false
    # The card whose page the bar is on, when that is another one: it comes back there.
    prop :shown_on, _Nilable(::Card), default: nil

    def view_template
      return if @card.nil?

      data = @remote ? { remote: true, undone: I18n.t('flash.cards.undone') } : {}
      card_undo(class: :@base, role: 'status', data:) do
        p(class: :@message) { @message }
        form(action: view_context.undo_card_path(@card), method: 'post', class: :@form) do
          input(type: 'hidden', name: '_method', value: 'patch')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          @token&.to_params&.each do |field, value|
            input(type: 'hidden', name: "undo[#{field}]", value: value.to_s)
          end
          input(type: 'hidden', name: 'shown_on', value: @shown_on.id) if @shown_on
          button(type: 'submit', class: :@button,
                 aria: { label: I18n.t('cards.panel.undo_label', message: @message) }) do
            I18n.t('cards.panel.undo')
          end
        end
        span(class: :@timer, data: { target: 'timer' }, aria: { hidden: 'true' })
      end
    end
  end
end
