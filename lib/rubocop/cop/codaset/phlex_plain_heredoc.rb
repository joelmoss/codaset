# frozen_string_literal: true

require_relative 'phlex_elements'

module RuboCop
  module Cop
    module Codaset
      # Keeps Phlex prose as one bare heredoc, per the user's "collapse consecutive `plain` calls
      # into a heredoc" preference:
      #
      # 1. `p { plain <<~_ ... _ }`: when `plain` is an element block's only expression, drop it.
      #    Phlex renders a string the block returns, so the heredoc alone is the same output.
      #    Autocorrected. Left alone when anything else is in the block, where `plain` is needed
      #    to put the text in its place among the other calls.
      # 2. Prose heredocs use `_` as the delimiter: `<<~TEXT` becomes `<<~_`. Checked only where
      #    the heredoc is Phlex text (a `plain` argument, or an element block's only expression),
      #    and a delimiter in `AllowedDelimiters` (`<<~JS` in a `code` block) names non-prose
      #    content and is kept. Autocorrected, both ends, unless a body line is itself `_`.
      # 3. An element block whose whole body is two or more `plain` calls of plain strings
      #    collapses into one heredoc. Not autocorrected: the line breaks and trailing spaces of
      #    the separate strings need a person to decide them.
      #
      # Deliberately not decided: a run of `plain` strings inside a block that also renders
      # elements or helpers. The preference leaves those as discrete calls ("interleaved"), and
      # whether a run in the middle of such a block is one paragraph is a judgement, not syntax.
      #
      # @example
      #   # bad
      #   p do
      #     plain <<~TEXT
      #       Deleting this organisation also deletes all of its projects and cards.
      #     TEXT
      #   end
      #
      #   # bad
      #   p do
      #     plain 'Deleting this organisation also deletes all of its projects and cards. '
      #     plain 'This cannot be undone.'
      #   end
      #
      #   # good
      #   p do
      #     <<~_
      #       Deleting this organisation also deletes all of its projects and cards.
      #       This cannot be undone.
      #     _
      #   end
      #
      #   # good: interleaved, so `plain` stays
      #   p do
      #     plain 'A '
      #     dfn { 'workroom' }
      #     plain ' is your own copy of a project.'
      #   end
      class PhlexPlainHeredoc < Base
        include PhlexElements
        include RangeHelp
        extend AutoCorrector

        MSG_PLAIN = "Drop `plain`: the block's heredoc renders on its own."
        MSG_DELIMITER = 'Use `_` as the delimiter for a prose heredoc, not `%<delimiter>s`.'
        MSG_COLLAPSE = 'Collapse consecutive `plain` strings into one heredoc as the block body.'
        RESTRICT_ON_SEND = %i[plain].freeze
        TEXT_METHODS = %i[squish strip chomp].freeze

        def on_send(node)
          return if !node.receiver.nil? || node.arguments.size != 1

          heredoc = text_heredoc(node.first_argument)
          return if heredoc.nil?

          check_plain(node) if sole_element_expression?(node)
          check_delimiter(heredoc)
        end

        def on_block(node)
          return if !phlex_element?(node.send_node) || node.body.nil?

          body = node.body
          if body.begin_type?
            check_collapse(body)
          elsif (heredoc = text_heredoc(body))
            check_delimiter(heredoc)
          end
        end

        private

          def check_plain(node)
            add_offense(node.loc.selector, message: MSG_PLAIN) do |corrector|
              corrector.remove(range_between(node.source_range.begin_pos,
                                             node.first_argument.source_range.begin_pos))
              corrector.remove(node.loc.end) if node.parenthesized?
            end
          end

          def check_delimiter(heredoc)
            delimiter = heredoc.source[/\A<<[~-]?(['"`]?)(\w+)\1/, 2]
            return if allowed_delimiters.include?(delimiter)

            add_offense(heredoc, message: format(MSG_DELIMITER, delimiter:)) do |corrector|
              next if heredoc.loc.heredoc_body.source.lines.any? { it.strip == '_' }

              corrector.replace(heredoc, heredoc.source.sub(delimiter, '_'))
              ending = heredoc.loc.heredoc_end
              corrector.replace(ending, ending.source.sub(delimiter, '_'))
            end
          end

          def check_collapse(body)
            statements = body.children
            return if !statements.all? { pure_plain?(it) }

            add_offense(range_between(statements.first.source_range.begin_pos,
                                      statements.last.source_range.end_pos),
                        message: MSG_COLLAPSE)
          end

          # `plain` with one argument that is nothing but text: no interpolation, no helper call.
          def pure_plain?(node)
            node.send_type? && node.receiver.nil? && node.method?(:plain) &&
              node.arguments.size == 1 && pure_string?(node.first_argument)
          end

          def pure_string?(node)
            node = unwrap_text_methods(node)
            node.str_type? || (node.dstr_type? && node.children.all? { pure_string?(it) })
          end

          # The heredoc behind a text expression: `<<~_` itself, or `<<~_.squish` and friends.
          def text_heredoc(node)
            node = unwrap_text_methods(node)
            node if node.type?(:str, :dstr) && node.heredoc?
          end

          def unwrap_text_methods(node)
            while node.send_type? && TEXT_METHODS.include?(node.method_name) && !node.receiver.nil?
              node = node.receiver
            end
            node
          end

          def sole_element_expression?(node)
            parent = node.parent
            parent&.block_type? && parent.body.equal?(node) && phlex_element?(parent.send_node)
          end

          def allowed_delimiters = Array(cop_config['AllowedDelimiters'])
      end
    end
  end
end
