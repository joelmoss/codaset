# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/errors_add_message')

class RuboCop::Cop::Codaset::ErrorsAddMessageTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  def test_flags_a_string_message
    assert_offense(<<~RUBY)
      errors.add(:title, 'is too shouty')
                         ^^^^^^^^^^^^^^^ Pass `errors.add` a symbol key and put the message in config/locales/en.yml.
    RUBY
    assert_no_corrections
  end

  def test_flags_an_interpolated_string_message_on_another_receiver
    assert_offense(<<~RUBY)
      @card.errors.add(:base, "\#{name} is taken")
                              ^^^^^^^^^^^^^^^^^^ Pass `errors.add` a symbol key and put the message in config/locales/en.yml.
    RUBY
  end

  def test_flags_a_translation_looked_up_inline
    assert_offense(<<~RUBY)
      errors.add(:title, I18n.t('cards.shouty'))
                         ^^^^^^^^^^^^^^^^^^^^^^ Pass `errors.add` a symbol key and put the message in config/locales/en.yml.
      errors.add(:title, t('.shouty'))
                         ^^^^^^^^^^^^ Pass `errors.add` a symbol key and put the message in config/locales/en.yml.
    RUBY
  end

  def test_flags_a_literal_message_option
    assert_offense(<<~RUBY)
      errors.add(:title, :invalid, message: 'is too shouty')
                                            ^^^^^^^^^^^^^^^ Pass `errors.add` a symbol key and put the message in config/locales/en.yml.
    RUBY
  end

  def test_allows_a_symbol_key_with_or_without_interpolation_options
    assert_no_offenses(<<~RUBY)
      errors.add(:organisation_id, :unauthorised)
      errors.add(:state, :unreachable, from: current_state, to: @pending_state)
      @resource.errors.add(:state, :moved_by_someone_else)
    RUBY
  end

  def test_allows_a_message_passed_through_from_elsewhere_which_is_not_decidable
    assert_no_offenses(<<~RUBY)
      @card.errors.add(:assignee, reason, message:)
    RUBY
  end

  def test_leaves_add_on_anything_but_errors_alone
    assert_no_offenses(<<~RUBY)
      set.add('value')
      list.add(:title, 'value')
    RUBY
  end

  private

    # The project's own Ruby, parsed as `bin/rubocop` parses it (TargetRubyVersion 4.0).
    def target_ruby_version = 4.0
    def parser_engine = :parser_prism

    def cop_class = RuboCop::Cop::Codaset::ErrorsAddMessage
end
