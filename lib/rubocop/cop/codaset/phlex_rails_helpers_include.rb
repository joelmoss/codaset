# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # Flags `include Phlex::Rails::Helpers::*` for helpers that only return a value — route
      # helpers, `time_ago_in_words`, `asset_url` — in Phlex views and components. Call those
      # through `view_context` instead (`view_context.card_path(card)`), which is the project's one
      # seam for Rails helpers. (The user's "use view_context, not helpers, in views" preference.)
      #
      # Helpers that write into the Phlex buffer are allowed, via `AllowedHelpers`: phlex-rails
      # registers them as output or builder-yielding helpers (`register_output_helper`,
      # `register_builder_yielding_helper`), and the adapter is what makes them work in Phlex.
      # `view_context.form_with { ... }` returns a string built by ActionView's capture rather
      # than yielding into the Phlex buffer, so for those the rule would be wrong.
      #
      # @example
      #   # bad
      #   include Phlex::Rails::Helpers::Routes
      #   a(href: card_path(card)) { ... }
      #
      #   # good
      #   a(href: view_context.card_path(card)) { ... }
      #
      #   # good — an output helper, which only the adapter can render
      #   include Phlex::Rails::Helpers::FormWith
      class PhlexRailsHelpersInclude < Base
        MSG = 'Call `view_context.%<helper>s` instead of including ' \
              '`Phlex::Rails::Helpers::%<name>s`. (An output or builder helper, which only the ' \
              'adapter can render, belongs in `AllowedHelpers` instead.)'
        RESTRICT_ON_SEND = %i[include helpers].freeze

        # @!method phlex_rails_helper(node)
        def_node_matcher :phlex_rails_helper, <<~PATTERN
          (const (const (const (const {nil? cbase} :Phlex) :Rails) :Helpers) $_)
        PATTERN

        def on_send(node)
          if node.method?(:helpers) && (node.receiver.nil? || node.receiver.self_type?)
            return add_offense(node, message: 'Use `view_context` instead of `helpers`.')
          end
          return if !node.receiver.nil?

          node.arguments.each do |argument|
            name = phlex_rails_helper(argument)
            next if name.nil? || allowed_helpers.include?(name.to_s)

            add_offense(argument, message: format(MSG, name:, helper: helper_name(name)))
          end
        end

        private

          def allowed_helpers = Array(cop_config['AllowedHelpers'])

          def helper_name(name)
            return 'some_path(...)' if name == :Routes

            name.to_s.gsub(/([a-z\d])([A-Z])/, '\1_\2').downcase
          end
      end
    end
  end
end
