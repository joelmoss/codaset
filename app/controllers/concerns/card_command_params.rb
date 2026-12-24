# frozen_string_literal: true

# The commands a card's page and board run, built from what a form posts. CardsController runs
# them, and CardConfirmationsController tries them to show what there is to confirm, so both read
# the same fields the same way.
module ControllerConcerns::CardCommandParams
  CONFIRMABLE = %w[move close reopen relocate undo].freeze

  private

    # What a form posted for one of them, by input name, to be posted again once confirmed.
    def card_command_fields
      fields = params.permit(:status_id, :before_card_id, :after_card_id, :outcome_id,
                             :project_id, :return_to).to_h
      return fields if params[:undo].blank?

      undo = params.expect(undo: Card::UndoToken.fields).to_h
      fields.merge(undo.transform_keys { "undo[#{it}]" })
    end

    # `confirmed` is given only by the page that showed what it confirms.
    def run_card_command(name, card)
      common = { card:, actor: Current.user, confirmed: params[:confirmed].presence }
      case name
      when 'move'
        Card::Move.call(**common, to: params[:status_id].to_s,
                                  before: params[:before_card_id], after: params[:after_card_id])
      when 'close'
        Card::Close.call(**common, outcome: Outcome.find_by(id: params[:outcome_id]))
      when 'reopen'
        Card::Reopen.call(**common)
      when 'relocate'
        Card::Relocate.call(**common, project: params[:project_id].to_s,
                                      status: params[:status_id].to_s)
      when 'undo'
        token = Card::UndoToken.from_params(params.expect(undo: Card::UndoToken.fields))
        Card::Undo.call(**common, **token.to_h)
      end
    end
end
