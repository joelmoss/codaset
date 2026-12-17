# frozen_string_literal: true

# Web actions can operate on the current position. A caller supplying the position it observed
# requires that exact history, checked after locking and reloading the card (ADR 0005).
class Card::HistoryCommand < Card::Command
  prop :expected_history_seq, _Nilable(Integer), default: nil

  private

    def lock_card!(**)
      lock_in_order!(**, cards: [@card])
      refuse!(:stale_history) if @expected_history_seq && @expected_history_seq != @card.history_seq
    end
end
