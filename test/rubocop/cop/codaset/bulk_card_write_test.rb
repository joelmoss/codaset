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

  def test_flags_bulk_dependents_on_card_associations
    assert_offense(<<~RUBY)
      has_many :cards, dependent: :nullify
                       ^^^^^^^^^^^^^^^^^^^ #{dependent_msg('nullify')}
      has_many :cards, inverse_of: :project, dependent: :delete_all
                                             ^^^^^^^^^^^^^^^^^^^^^^ #{dependent_msg('delete_all')}
      has_one :card, dependent: :delete
                     ^^^^^^^^^^^^^^^^^^ #{dependent_msg('delete')}
      belongs_to :card, dependent: :delete
                        ^^^^^^^^^^^^^^^^^^ #{dependent_msg('delete')}
      has_many :assigned_cards, class_name: 'Card', dependent: :nullify
                                                    ^^^^^^^^^^^^^^^^^^^ #{dependent_msg('nullify')}
    RUBY
  end

  def test_accepts_card_associations_that_restrict_or_destroy
    assert_no_offenses(<<~RUBY)
      has_many :cards, dependent: :restrict_with_exception
      has_many :cards, dependent: :destroy
      has_many :created_cards, class_name: 'Card', dependent: :restrict_with_error
      has_many :cards
      belongs_to :card, dependent: :destroy
      belongs_to :card, inverse_of: :comments
    RUBY
  end

  def test_accepts_bulk_dependents_on_other_associations
    assert_no_offenses(<<~RUBY)
      has_many :comments, dependent: :delete_all
      has_many :cards, class_name: 'Comment', dependent: :nullify
      has_many :events, class_name: 'CardEvent', dependent: :delete_all
    RUBY
  end

  private

    def dependent_msg(option)
      format(RuboCop::Cop::Codaset::BulkCardWrite::DEPENDENT_MSG, option:)
    end

    # The project's own Ruby, parsed as `bin/rubocop` parses it (TargetRubyVersion 4.0).
    def target_ruby_version = 4.0
    def parser_engine = :parser_prism

    def cop_class = RuboCop::Cop::Codaset::BulkCardWrite

    def msg(method)
      format(RuboCop::Cop::Codaset::BulkCardWrite::MSG, method:)
    end
end
