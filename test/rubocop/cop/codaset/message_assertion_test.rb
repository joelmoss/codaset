# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/message_assertion')

class RuboCop::Cop::Codaset::MessageAssertionTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  def test_rejects_translated_wording
    assert_offense(<<~RUBY)
      assert_equal 'Moved', flash[:notice]
                   ^^^^^^^ #{msg}
      assert_includes record.errors[:name], 'is blank'
                                            ^^^^^^^^^^ #{msg}
      assert_match /full/, action.refusal.message
                   ^^^^^^ #{msg}
    RUBY
  end

  def test_rejects_wrapped_messages_but_not_undo_metadata
    assert_offense(<<~RUBY)
      result = perform
      assert_equal 'Closed', result.message
                   ^^^^^^^^ #{msg}
      assert_equal 'Moved', flash[:undo]['message']
                   ^^^^^^^ #{msg}
      assert_equal 'Invalid', record.errors[:name].first
                   ^^^^^^^^^ #{msg}
      assert_equal 'Invalid', record.errors[:name][0]
                   ^^^^^^^^^ #{msg}
    RUBY
    assert_no_offenses(<<~RUBY)
      assert_equal 'move', flash[:undo]['action']
      assert_match /invalid/, error.message
      assert_equal I18n.t('commands.refused.closed'), result.message
    RUBY
  end

  def test_accepts_keys_and_unrelated_values
    assert_no_offenses(<<~RUBY)
      assert_equal :closed, result.reason
      assert record.errors.added?(:name, :blank)
      assert_equal I18n.t('flash.moved'), flash[:notice]
      assert_equal 'Moved', card.title
    RUBY
  end

  private

    def cop_class = RuboCop::Cop::Codaset::MessageAssertion
    def msg = cop_class::MSG
end
