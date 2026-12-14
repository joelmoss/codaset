# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # Flags a `pui-*` class name given in a Phlex view or component. `pui-` is Proscenium UI's
      # namespace: a name the app coins there can collide with one the gem adds later, and reads as
      # if the gem owned it. Use a CSS module class (`class: :@title`) instead. Selecting the
      # custom elements Proscenium UI defines, such as `pui-dropdown-container`, from CSS is fine;
      # test/lint/pui_namespace_test.rb keeps `.pui-*` class selectors out of the app's CSS.
      #
      # @example
      #   # bad
      #   li(class: 'pui-dropdown-item')
      #   div(class: [:@row, 'pui-row'])
      #
      #   # good
      #   li(class: :@item)
      class PuiClassName < Base
        MSG = '`pui-` is Proscenium UI\'s namespace. Use a CSS module class (`class: :@name`).'
        PREFIX = /(?:\A|\s)pui-/

        def on_pair(node)
          return if !node.key.sym_type? || node.key.value != :class

          [node.value, *node.value.each_descendant].each do |value|
            add_offense(value) if value.type?(:str, :sym) && PREFIX.match?(value.value.to_s)
          end
        end
      end
    end
  end
end
