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
      # An association does the same when its owner is destroyed with `dependent: :nullify`,
      # `:delete_all` or `:delete`: Rails writes the rows in one statement. So this also flags
      # those options on an association to cards (`has_many`, `has_one` or `belongs_to`) — one
      # named `cards` or `card`, or with `class_name: 'Card'`. Make the write a command and have
      # the association restrict, as Project's `has_many :cards` does for Projects::Destroy.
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
      #   has_many :cards, dependent: :nullify
      #
      #   # good
      #   card.update!(board_position: 1)
      #   has_many :cards, dependent: :restrict_with_exception
      class BulkCardWrite < Base
        MSG = '`%<method>s` skips callbacks: no transition write, no history number, no sync ' \
              'signal, and row locks outside LockOrder (ADR 0005). Write through the model, or ' \
              'disable inline with the reason it is safe.'
        DEPENDENT_MSG = '`dependent: :%<option>s` writes card rows in one statement: no ' \
                        'transition write, no history number, no sync signal, and row locks ' \
                        'outside LockOrder (ADR 0005). Restrict, and write through a command.'
        BULK_WRITES = %i[
          update_all update_columns update_column delete_all
          insert_all insert_all! upsert_all
        ].freeze
        ASSOCIATIONS = %i[has_many has_one belongs_to].freeze
        RESTRICT_ON_SEND = (BULK_WRITES + ASSOCIATIONS).freeze
        BULK_DEPENDENTS = %i[nullify delete_all delete].freeze
        CARD_NAMES = %i[cards card].freeze

        # @!method association(node)
        def_node_matcher :association, <<~PATTERN
          (send nil? {:has_many :has_one :belongs_to} (sym $_) ... (hash $...))
        PATTERN

        def on_send(node)
          if ASSOCIATIONS.include?(node.method_name)
            check_association(node)
          else
            add_offense(node.loc.selector, message: format(MSG, method: node.method_name))
          end
        end
        alias on_csend on_send

        private

          def check_association(node)
            name, pairs = association(node)
            return if name.nil?

            options = pairs.select { it.pair_type? && it.key.sym_type? }
                           .to_h { [it.key.value, it.value] }
            return if !card_association?(name, options)

            dependent = options[:dependent]
            # Not `exclude?`: RuboCop runs without ActiveSupport.
            bulk = dependent&.sym_type? && BULK_DEPENDENTS.include?(dependent.value)
            return if !bulk

            add_offense(dependent.parent, message: format(DEPENDENT_MSG, option: dependent.value))
          end

          def card_association?(name, options)
            class_name = options[:class_name]
            return class_name.value.to_s == 'Card' if class_name&.type?(:str, :sym)

            CARD_NAMES.include?(name)
          end
      end
    end
  end
end
