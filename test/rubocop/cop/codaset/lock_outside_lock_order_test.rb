# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/lock_outside_lock_order')

class RuboCop::Cop::Codaset::LockOutsideLockOrderTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  MSG = 'Row lock outside LockOrder (ADR 0005). Take it through `lock_in_order!` / ' \
        '`LockOrder.lock!`, so every writer keeps the one lock order.'

  def test_flags_lock_bang
    assert_offense(<<~RUBY)
      card.lock!
           ^^^^^ #{MSG}
      lock!
      ^^^^^ #{MSG}
      card&.lock!('FOR NO KEY UPDATE')
            ^^^^^ #{MSG}
    RUBY
  end

  def test_flags_with_lock
    assert_offense(<<~RUBY)
      otp.with_lock { otp.consume! }
          ^^^^^^^^^ #{MSG}
    RUBY
  end

  def test_flags_lock_on_a_relation
    assert_offense(<<~RUBY)
      Card.where(project:).lock.to_a
                           ^^^^ #{MSG}
      Card.lock('FOR UPDATE').find(id)
           ^^^^ #{MSG}
    RUBY
  end

  def test_flags_a_lock_option
    assert_offense(<<~RUBY)
      Card.find_by(id:, lock: true)
                        ^^^^^^^^^^ #{MSG}
      Card.find(id, lock: 'FOR UPDATE')
                    ^^^^^^^^^^^^^^^^^^ #{MSG}
    RUBY
  end

  def test_accepts_the_lock_order
    assert_no_offenses(<<~RUBY)
      LockOrder.lock!(statuses: [from, to], cards: [card])
      ::LockOrder.lock!(cards: [card])
      lock_in_order!(shared: [workflow], cards: [card])
      LockOrder.each_card(cards, at: statuses) { it }
    RUBY
  end

  def test_accepts_what_is_not_a_lock
    assert_no_offenses(<<~RUBY)
      Card.where(project:).lock(false).to_a
      Card.find_by(id:, lock: false)
      render Components::Sync::Locks.new(locked: true)
      'Gemfile.lock'
    RUBY
  end

  private

    # The project's own Ruby, parsed as `bin/rubocop` parses it (TargetRubyVersion 4.0).
    def target_ruby_version = 4.0
    def parser_engine = :parser_prism

    def cop_class = RuboCop::Cop::Codaset::LockOutsideLockOrder
end
