# frozen_string_literal: true

require_relative 'phlex_elements'

module RuboCop
  module Cop
    module Codaset
      # Flags a `style:` attribute on a Phlex element. The app's content security policy refuses
      # inline style attributes, so the style silently never applies in the browser. Use a class
      # from the view's or component's CSS module, or a custom property set from CSS.
      #
      # Only receiverless element methods are checked, so `Foo.new(style: :compact)` and helper
      # keywords that happen to be called `style` are left alone. Not autocorrected.
      #
      # @example
      #   # bad
      #   div(style: 'display: none') { ... }
      #
      #   # good
      #   div(class: :@hidden) { ... }
      class InlineStyleAttribute < Base
        include PhlexElements

        MSG = 'The content security policy refuses inline styles; use a CSS module class instead.'
        RESTRICT_ON_SEND = PhlexElements::ELEMENTS.to_a.freeze

        def on_send(node)
          return if !phlex_element?(node)

          node.arguments.select(&:hash_type?).flat_map(&:pairs).each do |pair|
            next if !pair.key.sym_type? || pair.key.value != :style

            add_offense(pair)
          end
        end
      end
    end
  end
end
