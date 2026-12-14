# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/board_position_write')

class RuboCop::Cop::Codaset::BoardPositionWriteTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  def test_flags_direct_writes
    assert_offense(<<~RUBY)
      card.board_position = 1
      ^^^^^^^^^^^^^^^^^^^^^^^ #{msg}
      card&.update!(title: 'x', board_position: 1)
                                ^^^^^^^^^^^^^^^^^ #{msg}
      card['board_position'] = n
      ^^^^^^^^^^^^^^^^^^^^^^^^^^ #{msg}
    RUBY
  end

  def test_flags_counter_changes_even_when_saved_later
    assert_offense(<<~RUBY)
      card.increment!(:board_position)
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{msg}
      card.decrement!('board_position')
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{msg}
      card.increment(:board_position).save!
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{msg}
      card.decrement(:board_position).save!
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{msg}
      Card.update_counters(id, board_position: 2)
                               ^^^^^^^^^^^^^^^^^ #{msg}
    RUBY
  end

  def test_allows_ordering_and_unrelated_writes
    assert_no_offenses(<<~RUBY)
      Card.order(board_position: :asc)
      card.increment(:votes)
      card.update!(title: card.board_position.to_s)
    RUBY
  end

  private

    def cop_class = RuboCop::Cop::Codaset::BoardPositionWrite
    def msg = cop_class::MSG
end
