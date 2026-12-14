# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # Flags a controller writing a record's position through Stateful (ADR 0003).
      #
      # Stateful's own graph only checks "a live status of this card's workflow". Whether a person
      # may make the move — restricted movement, entry rules, card limits — is Workflow::Rules' to
      # say, and only a command in app/commands/ asks it, under the one lock order (ADR 0005). So a
      # controller never calls `transition_to!`, `record_transition!`, `record_initial_transition!`
      # or Card#arrive! (which writes through `record_transition!`), never assigns `state=`, and
      # never passes `state:` to a save. It calls the command (Card::Move, Card::Close, ...).
      #
      # @example
      #   # bad
      #   card.transition_to!(status.id)
      #   card.state = status.id
      #   card.update!(state: status.id)
      #
      #   # good
      #   Card::Move.call(card:, status:, actor: Current.user)
      class PositionWriteInController < Base
        MSG = 'A controller moves a card through its command (Card::Move, Card::Close, ...), ' \
              'which asks Workflow::Rules; `%<call>s` skips them (ADR 0003).'
        TRANSITIONS = %i[
          transition_to! record_transition! record_initial_transition! arrive! state=
        ].freeze
        SAVES = %i[update update! assign_attributes attributes= new create create! build].freeze
        RESTRICT_ON_SEND = (TRANSITIONS + SAVES).freeze

        def on_send(node)
          if TRANSITIONS.include?(node.method_name)
            return if node.receiver.nil?

            add_offense(node, message: format(MSG, call: node.method_name))
          else
            state_pair = state_pair_in(node)
            add_offense(state_pair, message: format(MSG, call: 'state:')) if state_pair
          end
        end
        alias on_csend on_send

        private

          def state_pair_in(node)
            node.arguments.each do |argument|
              next if !argument.hash_type?

              pair = argument.pairs.find { it.key.sym_type? && it.key.value == :state }
              return pair if pair
            end
            nil
          end
      end
    end
  end
end
