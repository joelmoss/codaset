# frozen_string_literal: true

require_relative 'attribute_writes'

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
        include AttributeWrites

        MSG = 'A controller moves a card through its command (Card::Move, Card::Close, ...), ' \
              'which asks Workflow::Rules; `%<call>s` skips them (ADR 0003).'
        TRANSITIONS = %i[
          transition_to! record_transition! record_initial_transition! arrive! state=
        ].freeze
        RESTRICT_ON_SEND = (TRANSITIONS + HASH_WRITES + SINGLE_ATTRIBUTE_WRITES).freeze

        def_node_matcher :controller_store?, <<~PATTERN
          {
            (send {nil? self} {:session :flash :cookies :params})
            (send (send {nil? self} :flash) :now)
            (send (send {nil? self} :cookies) {:signed :encrypted :permanent})
          }
        PATTERN

        def on_send(node)
          if TRANSITIONS.include?(node.method_name)
            return if node.receiver.nil?

            add_offense(node, message: format(MSG, call: node.method_name))
          else
            return if node.method?(:[]=) && controller_store?(node.receiver)

            write = attribute_write(node, 'state')
            add_offense(write, message: format(MSG, call: 'state:')) if write
          end
        end
        alias on_csend on_send
      end
    end
  end
end
