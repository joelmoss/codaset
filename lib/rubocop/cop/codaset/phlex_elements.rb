# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # The HTML element methods Phlex defines (`Phlex::HTML::StandardElements` and
      # `VoidElements`), so a cop can tell `div(style: ...)` — an element — from
      # `Foo.new(style: :compact)` or a helper that happens to take the same keyword. Shared by
      # the Phlex cops in this directory, which `require_relative` it; it is not a cop itself.
      module PhlexElements
        ELEMENTS = %i[
          a abbr address area article aside audio b base bdi bdo blockquote body br button canvas
          caption cite code col colgroup data datalist dd del details dfn dialog div dl dt em embed
          fencedframe fieldset figcaption figure footer form h1 h2 h3 h4 h5 h6 head header hgroup
          hr html i iframe img input ins kbd label legend li link main map mark menu meta meter nav
          noscript object ol optgroup option output p picture pre progress q rp rt ruby s samp
          script search section select selectedcontent slot small source span strong style sub
          summary sup svg table tbody td template textarea tfoot th thead time title tr track u ul
          var video wbr
        ].to_set.freeze

        private

          # A receiverless call to an element method: `div(...)`, not `form.div` or `div.foo`.
          def phlex_element?(node)
            node.send_type? && node.receiver.nil? && ELEMENTS.include?(node.method_name)
          end
      end
    end
  end
end
