# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # Flags the Rails `tag` helper in Phlex views and components. Phlex's own element methods
      # are the idiom here — `div(class: :x) { ... }`, not `tag.div(class: :x) { ... }` — and
      # `tag` only works by pulling in `Phlex::Rails::Helpers::Tag` for no gain. (The user's
      # "prefer block element methods over tag.*" preference.)
      #
      # Not autocorrected: `tag.div('text', class: :x)` moves its content into a block, and
      # `tag(:div)`/`tag.public_send(...)` have no single rewrite.
      #
      # @example
      #   # bad
      #   tag.div(class: :card) { title }
      #
      #   # good
      #   div(class: :card) { title }
      class PhlexTagHelper < Base
        MSG = 'Use a Phlex element method (`div { ... }`), not the Rails `tag` helper.'
        RESTRICT_ON_SEND = %i[tag].freeze

        def on_send(node)
          return if !node.receiver.nil?

          parent = node.parent
          target = parent&.send_type? && parent.receiver.equal?(node) ? parent : node
          add_offense(target)
        end
      end
    end
  end
end
