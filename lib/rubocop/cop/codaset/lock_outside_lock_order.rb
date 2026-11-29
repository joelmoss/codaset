# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # Flags a row lock taken anywhere but through LockOrder (ADR 0005).
      #
      # Every write that locks or moves cards keeps one lock order — workflows, projects, statuses,
      # then cards, each in id order — and LockOrder's ledger is what checks it, on every run. A
      # lock taken beside the ledger is invisible to that check: across the review rounds of
      # PR #91, every deadlock and lost update found was a code path that took its own row locks.
      # So a lock goes through `lock_in_order!` (a command) or `LockOrder.lock!`, and a lock that
      # genuinely sits outside the order carries an inline disable with the reason it is safe.
      #
      # RuboCop has no types, so this cannot tell a card's `lock!` from any other's: it flags
      # them all.
      #
      # @example
      #   # bad
      #   card.lock!
      #   card.with_lock { ... }
      #   Card.where(project:).lock.to_a
      #   Card.lock('FOR UPDATE').find(id)
      #   Card.find_by(id:, lock: true)
      #
      #   # good
      #   lock_in_order!(statuses: [from, to], cards: [card])
      #   LockOrder.lock!(cards: [card])
      class LockOutsideLockOrder < Base
        MSG = 'Row lock outside LockOrder (ADR 0005). Take it through `lock_in_order!` / ' \
              '`LockOrder.lock!`, so every writer keeps the one lock order.'
        RESTRICT_ON_SEND = %i[lock! with_lock lock].freeze

        # @!method lock_order_receiver?(node)
        def_node_matcher :lock_order_receiver?, '(const {nil? cbase} :LockOrder)'

        # @!method lock_option?(node)
        def_node_matcher :lock_option?, '(pair (sym :lock) {true str dstr})'

        def on_send(node)
          return if lock_order_receiver?(node.receiver)
          return if node.method?(:lock) && node.first_argument&.false_type?

          add_offense(node.loc.selector)
        end
        alias on_csend on_send

        def on_pair(node)
          add_offense(node) if lock_option?(node)
        end
      end
    end
  end
end
