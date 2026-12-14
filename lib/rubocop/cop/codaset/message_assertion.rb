# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # Literal comparisons couple tests to translations. Target Rails message sources rather
      # than arbitrary strings in a response or exceptions from other libraries.
      class MessageAssertion < Base
        MSG = 'Assert a locale key with errors.added?, result.reason or I18n.t.'
        RESTRICT_ON_SEND = %i[assert_equal assert_includes assert_match].freeze

        def_node_matcher :message?, <<~PATTERN
          {
            (send (send _ :errors) :[] _)
            (send (send (send _ :errors) :[] _) {:first :last})
            (send (send (send _ :errors) :[] _) :[] (int _))
            (send (send nil? :flash) :[] _)
            (send (send (send nil? :flash) :[] _) :[] {(str "message") (sym :message)})
            (send _ :reason)
            (send (send _ :refusal) :message)
            (send {(lvar :result) (ivar :@result) (send nil? :result)} :message)
          }
        PATTERN

        def on_send(node)
          expected, actual = node.arguments
          expected, actual = actual, expected if node.method?(:assert_includes)
          return if !message?(actual)
          return if !expected&.type?(:str, :dstr, :regexp)

          add_offense(expected)
        end
      end
    end
  end
end
