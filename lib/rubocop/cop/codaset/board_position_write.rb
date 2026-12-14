# frozen_string_literal: true

require_relative 'attribute_writes'

module RuboCop
  module Cop
    module Codaset
      # Move renumbers siblings under the column lock without locking each sibling. Only permit
      # writers whose lock tests cover both source and destination statuses before the card.
      class BoardPositionWrite < Base
        include AttributeWrites

        MSG = 'Write board_position through Card::Move or Card::Relocate under the status locks.'
        RESTRICT_ON_SEND = (HASH_WRITES + SINGLE_ATTRIBUTE_WRITES + %i[board_position=]).freeze

        def on_send(node)
          write = node.method?(:board_position=) ? node : attribute_write(node, 'board_position')
          add_offense(write) if write
        end
        alias on_csend on_send
      end
    end
  end
end
