# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/inline_message')

class RuboCop::Cop::Codaset::InlineMessageTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  def test_flags_a_string_assigned_to_the_flash
    assert_offense(<<~RUBY)
      flash[:notice] = 'Card moved.'
                       ^^^^^^^^^^^^^ #{msg}
      flash.now[:alert] = "\#{card} is closed"
                          ^^^^^^^^^^^^^^^^^^^ #{msg}
    RUBY
  end

  def test_flags_a_string_given_to_a_flash_setter
    assert_offense(<<~RUBY)
      flash.notice = 'Saved.'
                     ^^^^^^^^ #{msg}
      flash.now.alert = "\#{card} is closed"
                        ^^^^^^^^^^^^^^^^^^^ #{msg}
    RUBY
  end

  def test_flags_a_string_notice_or_alert_option
    assert_offense(<<~RUBY)
      redirect_to cards_path, notice: 'Card moved.'
                                      ^^^^^^^^^^^^^ #{msg}
      redirect_to cards_path, alert: "Refused: \#{reason}", status: :see_other
                                     ^^^^^^^^^^^^^^^^^^^^ #{msg}
      respond_with card, flash: { notice: 'Saved.' }
                                          ^^^^^^^^ #{msg}
    RUBY
  end

  def test_flags_a_string_mail_subject
    assert_offense(<<~RUBY)
      mail to: email_address, subject: 'Your sign-in code'
                                       ^^^^^^^^^^^^^^^^^^^ #{msg}
      default subject: 'Codaset'
                       ^^^^^^^^^ #{msg}
    RUBY
  end

  def test_accepts_messages_from_the_locale_file
    assert_no_offenses(<<~RUBY)
      flash[:notice] = t('flash.cards.moved')
      flash.now[:alert] = result.message
      flash.notice = t('flash.cards.moved')
      flash.now.alert = result.message
      flash[:notice] = [flash[:notice], *warnings].compact.join(' ')
      redirect_to cards_path, notice: t('flash.cards.moved'), alert: I18n.t('x')
      mail to: email_address
      mail to: email_address, subject: default_i18n_subject(code:)
    RUBY
  end

  def test_accepts_strings_that_are_not_messages
    assert_no_offenses(<<~RUBY)
      flash[:undo] = 'card-123'
      session[:notice] = 'x'
      session.notice = 'x'
      flash.keep = 'x'
      search(subject: 'bugs')
      params.expect(card: [:title])
    RUBY
  end

  private

    # The project's own Ruby, parsed as `bin/rubocop` parses it (TargetRubyVersion 4.0).
    def target_ruby_version = 4.0
    def parser_engine = :parser_prism

    def cop_class = RuboCop::Cop::Codaset::InlineMessage
    def msg = RuboCop::Cop::Codaset::InlineMessage::MSG
end
