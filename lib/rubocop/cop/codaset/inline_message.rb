# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # Flags a user-facing message written inline in a controller or mailer: a string given as a
      # flash (`flash[:notice] = '…'`, `flash.now[:alert] = '…'`), as a `notice:` or `alert:`
      # option, or as a mail's `subject:`. Messages live in config/locales/en.yml and are referred
      # to by key, so copy changes in one place and tests assert the key, not the wording.
      # Codaset/ErrorsAddMessage does the same for `errors.add`.
      #
      # A mailer needs no `subject:` at all: `mail` reads
      # `<mailer_name>.<action>.subject` from the locale file by itself.
      #
      # @example
      #   # bad
      #   redirect_to cards_path, notice: 'Card moved.'
      #   flash[:alert] = "#{card} is closed"
      #   mail to:, subject: 'Your sign-in code'
      #
      #   # good
      #   redirect_to cards_path, notice: t('flash.cards.moved')
      #   flash[:alert] = t('commands.refused.closed', card:)
      #   mail to:
      class InlineMessage < Base
        MSG = 'Put this message in config/locales/en.yml and refer to it by key.'
        FLASH_KEYS = %i[notice alert].freeze
        SUBJECT_SENDS = %i[mail default].freeze
        RESTRICT_ON_SEND = %i[[]=].freeze

        # @!method flash_assignment(node)
        def_node_matcher :flash_assignment, <<~PATTERN
          (send {(send nil? :flash) (send (send nil? :flash) :now)} :[]= (sym $_) $_)
        PATTERN

        def on_send(node)
          key, value = flash_assignment(node)
          add_offense(value) if FLASH_KEYS.include?(key) && text?(value)
        end

        def on_pair(node)
          return if !node.key.sym_type? || !text?(node.value)

          key = node.key.value
          add_offense(node.value) if FLASH_KEYS.include?(key) || (key == :subject && mail?(node))
        end

        private

          def text?(node) = node&.type?(:str, :dstr)

          def mail?(pair)
            send = pair.parent&.parent
            send&.send_type? && send.receiver.nil? && SUBJECT_SENDS.include?(send.method_name)
          end
      end
    end
  end
end
