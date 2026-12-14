# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # Move renumbers siblings under the column lock without locking each sibling. Only permit
      # writers whose lock tests cover both source and destination statuses before the card.
      class BoardPositionWrite < Base
        MSG = 'Write board_position through Card::Move or Card::Relocate under the status locks.'
        RESTRICT_ON_SEND = %i[
          board_position= []= write_attribute update_attribute update_attribute! update_column
          update update! update_columns assign_attributes attributes= create create! new build
        ].freeze

        def on_send(node)
          case node.method_name
          when :board_position=
            add_offense(node)
          when :[]=, :write_attribute, :update_attribute, :update_attribute!, :update_column
            add_offense(node) if position?(node.first_argument)
          else
            node.arguments.select(&:hash_type?).each do |hash|
              hash.pairs.each { |pair| add_offense(pair) if position?(pair.key) }
            end
          end
        end
        alias on_csend on_send

        private

          def position?(key) = key&.type?(:sym, :str) && key.value.to_s == 'board_position'
      end
    end
  end
end
