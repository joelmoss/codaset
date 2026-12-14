# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/position_write_in_controller')

class RuboCop::Cop::Codaset::PositionWriteInControllerTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  def test_flags_stateful_writes
    assert_offense(<<~RUBY)
      card.transition_to!(status.id)
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{msg('transition_to!')}
      @card.record_transition!(status.id, metadata: {})
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{msg('record_transition!')}
      card&.record_initial_transition!(status.id)
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{msg('record_initial_transition!')}
      card.arrive!(status.id, metadata: {})
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{msg('arrive!')}
    RUBY
  end

  def test_flags_assigning_state
    assert_offense(<<~RUBY)
      card.state = params[:status_id]
      ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ #{msg('state=')}
    RUBY
  end

  def test_flags_state_passed_to_a_save
    assert_offense(<<~RUBY)
      card.update!(title: 'x', state: status.id)
                               ^^^^^^^^^^^^^^^^ #{msg('state:')}
      Card.create(state: status.id)
                  ^^^^^^^^^^^^^^^^ #{msg('state:')}
      card.assign_attributes(state: status.id)
                             ^^^^^^^^^^^^^^^^ #{msg('state:')}
    RUBY
  end

  def test_distinguishes_controller_storage_from_indexed_record_writes
    assert_no_offenses(<<~RUBY)
      session[:state] = value
      flash[:state] = value
      flash.now['state'] = value
      self.cookies.signed[:state] = value
      params[:state] = value
    RUBY
    assert_offense(<<~RUBY)
      card[:state] = value
      ^^^^^^^^^^^^^^^^^^^^ #{msg('state:')}
      @card['state'] = value
      ^^^^^^^^^^^^^^^^^^^^^^ #{msg('state:')}
    RUBY
  end

  def test_accepts_commands_and_reads
    assert_no_offenses(<<~RUBY)
      Card::Move.call(card:, status:, actor: Current.user)
      card.update!(title: 'x')
      render locals: { state: card.state }
      redirect_to card_path(card, state: 'open')
      card.can_transition_to?(status.id)
    RUBY
  end

  def test_accepts_a_bare_method_named_like_a_transition
    assert_no_offenses(<<~RUBY)
      transition_to!(status.id)
    RUBY
  end

  private

    # The project's own Ruby, parsed as `bin/rubocop` parses it (TargetRubyVersion 4.0).
    def target_ruby_version = 4.0
    def parser_engine = :parser_prism

    def cop_class = RuboCop::Cop::Codaset::PositionWriteInController

    def msg(call)
      format(RuboCop::Cop::Codaset::PositionWriteInController::MSG, call:)
    end
end
