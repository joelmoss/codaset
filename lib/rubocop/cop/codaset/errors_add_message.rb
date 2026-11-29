# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # Flags `errors.add` given its message inline — a string, an interpolated string, or an
      # `I18n.t(...)`/`t(...)` lookup — instead of a symbol key whose message lives in
      # config/locales/en.yml under `activerecord.errors.models.<model>.attributes.<attr>.<key>`.
      # A key keeps copy in the locale file and lets tests assert `errors.added?(:attr, :key)`
      # rather than wording. A literal `message:` string is the same thing by another route.
      # (The user's "error/flash messages live in locale files" preference.)
      #
      # Not autocorrected: the fix needs a key name and a locale entry.
      #
      # @example
      #   # bad
      #   errors.add(:title, 'is too shouty')
      #   errors.add(:title, I18n.t('cards.shouty'))
      #   errors.add(:title, :invalid, message: 'is too shouty')
      #
      #   # good
      #   errors.add(:title, :shouty)
      class ErrorsAddMessage < Base
        MSG = 'Pass `errors.add` a symbol key and put the message in config/locales/en.yml.'
        RESTRICT_ON_SEND = %i[add].freeze

        # @!method errors_add?(node)
        def_node_matcher :errors_add?, <<~PATTERN
          (send (send _ :errors) :add _ ...)
        PATTERN

        # @!method translation?(node)
        def_node_matcher :translation?, <<~PATTERN
          (send {nil? (const {nil? cbase} :I18n)} {:t :translate} ...)
        PATTERN

        def on_send(node)
          return if !errors_add?(node)

          type = node.arguments[1]
          add_offense(type) if inline_message?(type)

          options = node.arguments.last
          return if !options&.hash_type?

          options.pairs.each do |pair|
            next if !pair.key.sym_type? || pair.key.value != :message

            add_offense(pair.value) if inline_message?(pair.value)
          end
        end

        private

          def inline_message?(node)
            return false if node.nil?

            node.type?(:str, :dstr) || translation?(node)
          end
      end
    end
  end
end
