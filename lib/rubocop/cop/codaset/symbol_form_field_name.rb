# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # Flags a Phlex form control whose `name:` is a symbol. Phlex dasherises symbol attribute
      # values, so `input(name: :status_id)` renders `name="status-id"` and the form posts a param
      # the controller never reads. That shipped as a real bug (fixed in bd6eca3). Use a string.
      #
      # Autocorrected to the string of the symbol, which is unsafe in the strict sense: it changes
      # the posted param name whenever the symbol has an underscore — which is the bug being fixed.
      #
      # @example
      #   # bad
      #   input(type: :hidden, name: :status_id, value:)
      #
      #   # good
      #   input(type: :hidden, name: 'status_id', value:)
      class SymbolFormFieldName < Base
        extend AutoCorrector

        MSG = 'Use a string for `name:`; Phlex dasherises symbols, so `:%<sym>s` posts ' \
              '`%<posted>s`.'
        RESTRICT_ON_SEND = %i[input select textarea button].freeze

        def on_send(node)
          return if !node.receiver.nil?

          node.arguments.select(&:hash_type?).flat_map(&:pairs).each do |pair|
            next if !pair.key.sym_type? || pair.key.value != :name || !pair.value.sym_type?

            check(pair.value)
          end
        end

        private

          def check(value)
            sym = value.value.to_s
            add_offense(value, message: format(MSG, sym:, posted: sym.tr('_', '-'))) do |corrector|
              corrector.replace(value, "'#{sym}'")
            end
          end
      end
    end
  end
end
