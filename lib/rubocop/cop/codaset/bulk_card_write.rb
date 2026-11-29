# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # Flags a write that goes straight to SQL past the model (ADR 0005).
      #
      # `update_all`, `update_column(s)`, `delete_all` and `insert_all`/`upsert_all` run no
      # callbacks. On a card that skips everything its save does: the transition write and its
      # history number (Card#lock_for_transition!), and the sync signal every open page refetches
      # on — and the UPDATE locks each row it touches, outside the one lock order. Across the review
      # rounds of PR #91, every concurrency bug found was a path like this or one that took its own
      # locks (Codaset/LockOutsideLockOrder).
      #
      # RuboCop has no types, so this flags the call on any model. Where a bulk write is deliberate
      # and safe — rows nobody signals on, taken under a lock that already serialises it — it
      # carries an inline disable saying why; a file whose every bulk write is like that is
      # excluded in .rubocop.yml.
      #
      # @example
      #   # bad
      #   project.cards.update_all(project_id: nil)
      #   card.update_columns(board_position: 1)
      #
      #   # good
      #   card.update!(board_position: 1)
      class BulkCardWrite < Base
        MSG = '`%<method>s` skips callbacks: no transition write, no history number, no sync ' \
              'signal, and row locks outside LockOrder (ADR 0005). Write through the model, or ' \
              'disable inline with the reason it is safe.'
        RESTRICT_ON_SEND = %i[
          update_all update_columns update_column delete_all
          insert_all insert_all! upsert_all
        ].freeze

        def on_send(node)
          add_offense(node.loc.selector, message: format(MSG, method: node.method_name))
        end
        alias on_csend on_send
      end
    end
  end
end
