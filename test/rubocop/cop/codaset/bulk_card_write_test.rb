# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/bulk_card_write')

class RuboCop::Cop::Codaset::BulkCardWriteTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  def test_flags_bulk_updates
    assert_offense(<<~RUBY)
      project.cards.update_all(project_id: nil)
                    ^^^^^^^^^^ #{msg('update_all')}
      card.update_columns(board_position: 1)
           ^^^^^^^^^^^^^^ #{msg('update_columns')}
      card&.update_column(:board_position, 1)
            ^^^^^^^^^^^^^ #{msg('update_column')}
    RUBY
  end

  def test_flags_bulk_deletes_and_inserts
    assert_offense(<<~RUBY)
      Card.where(project:).delete_all
                           ^^^^^^^^^^ #{msg('delete_all')}
      Card.insert_all(rows)
           ^^^^^^^^^^ #{msg('insert_all')}
      Card.insert_all!(rows)
           ^^^^^^^^^^^ #{msg('insert_all!')}
      Card.upsert_all(rows)
           ^^^^^^^^^^ #{msg('upsert_all')}
    RUBY
  end

  def test_accepts_writes_through_the_model
    assert_no_offenses(<<~RUBY)
      card.update!(board_position: 1)
      project.cards.find_each { it.transition_to!(status.id) }
      siblings.insert(index, card)
      has_many :project_workflows, dependent: :delete_all
    RUBY
  end

  private

    # The project's own Ruby, parsed as `bin/rubocop` parses it (TargetRubyVersion 4.0).
    def target_ruby_version = 4.0
    def parser_engine = :parser_prism

    def cop_class = RuboCop::Cop::Codaset::BulkCardWrite

    def msg(method)
      format(RuboCop::Cop::Codaset::BulkCardWrite::MSG, method:)
    end
end
