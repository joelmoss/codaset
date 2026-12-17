# frozen_string_literal: true

# Execute a move offered by Card::Actions. Advance may skip a blocked destination, so lock all
# candidates before the card, then resolve the verb against the live rules and occupancy. An
# explicit move only needs its two statuses. Card::Move shares this ledger and checks the move.
class Card::TakeAction < Card::HistoryCommand
  prop :verb, String
  prop :status_id, _Nilable(String), default: nil

  def perform
    source = @card.status
    workflow = source.workflow
    lock_in_order!(shared: [workflow])
    destinations = workflow.statuses.active
    if @status_id && %w[move pause].include?(@verb)
      destinations = destinations.where(id: @status_id)
    end
    lock_card!(statuses: [source, *destinations])
    refuse!(:card_moved) if @card.current_state != source.id
    refuse!(:closed) if @card.closed?

    destination = resolve(Card::Actions.new(@card, actor: @actor))
    refuse!(:action_unavailable) if !destination || destination.current?

    adopt(Card::Move.call(card: @card, actor: @actor, to: destination.status))
  end

  private

    def resolve(panel)
      case @verb
      when 'move'
        panel.moves.find { it.status.id == @status_id }
      when 'pause'
        return panel.pauses.find { it.status.id == @status_id } if @status_id

        refuse!(:pause_destination_needed) if panel.pauses.many?
        panel.pauses.first
      when 'advance', 'resume'
        panel.primary if panel.primary&.verb.to_s == @verb
      end
    end
end
