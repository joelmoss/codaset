# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # Flags `aria: { hidden: true }` and `aria_hidden: true`. Phlex renders a `true` value as a
      # bare attribute, so either becomes `aria-hidden`, whose empty value ARIA reads as undefined,
      # not true: the element stays in the accessibility tree and a screen reader reads it out.
      # Spell the value as a string. Autocorrected.
      #
      # Any hash in a view or component, not only an element's: an SVG's children are called on
      # their builder (`s.path(aria: ...)`), and an attribute hash may be built before it is passed.
      #
      # @example
      #   # bad
      #   span(class: :@dot, aria: { hidden: true })
      #   li(role: 'separator', aria_hidden: true)
      #
      #   # good
      #   span(class: :@dot, aria: { hidden: 'true' })
      #   li(role: 'separator', aria_hidden: 'true')
      class BareAriaHidden < Base
        extend AutoCorrector

        MSG = "Phlex renders `true` as a bare `aria-hidden`, which hides nothing; use `'true'`."

        def on_pair(node)
          return if !node.value.true_type? || !aria_hidden?(node)

          add_offense(node.value) { |corrector| corrector.replace(node.value, "'true'") }
        end

        private

          def aria_hidden?(pair)
            key = symbol_key(pair)
            return true if key == :aria_hidden
            return false if key != :hidden

            outer = pair.parent&.parent
            outer&.pair_type? && symbol_key(outer) == :aria
          end

          def symbol_key(pair) = pair.key.sym_type? ? pair.key.value : nil
      end
    end
  end
end
