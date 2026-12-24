# frozen_string_literal: true

require 'test_helper'

# What an undo bar carries from the action it offers to take back to Card::Undo: written into the
# flash or the bar's hidden fields as strings, and read back from them.
class Card::UndoTokenTest < ActiveSupport::TestCase
  test 'survives the round trip through a form or the flash' do
    token = Card::UndoToken.new(action: 'relocate', status_id: 's1', project_id: 'p1', seq: 3,
                                reopen: true)

    assert_equal token, Card::UndoToken.from_params(token.to_params)
    assert_equal token, Card::UndoToken.from_params(token.to_params.transform_values(&:to_s))
  end

  test 'keeps where a child stood under its former parent' do
    token = Card::UndoToken.new(action: 'parent', link: 2, parent_id: 'c1', after_id: 'c2',
                                position: 4)

    assert_equal token, Card::UndoToken.from_params(token.to_params.transform_values(&:to_s))
  end

  # Card::Undo refuses a token with no history number as stale, so a garbled one is never read as
  # some number a card might be at.
  test 'reads a history number that is not a whole number as none' do
    %w[x 3.5 0x3 1e2].each do |seq|
      assert_nil Card::UndoToken.from_params('action' => 'move', 'seq' => seq).seq, seq
    end
    assert_equal 10, Card::UndoToken.from_params('action' => 'move', 'seq' => '010').seq
  end

  test 'leaves out what it does not carry, which reads back as none' do
    token = Card::UndoToken.new(action: 'close')

    assert_equal({ 'action' => 'close', 'reopen' => false }, token.to_params)
    assert_nil Card::UndoToken.from_params('action' => 'move', 'project_id' => '').project_id
  end

  test 'reads reopen from the strings a form posts' do
    assert Card::UndoToken.from_params('action' => 'move', 'reopen' => 'true').reopen
    assert_not Card::UndoToken.from_params('action' => 'move', 'reopen' => 'false').reopen
    assert_not Card::UndoToken.from_params('action' => 'move').reopen
  end

  test 'ignores anything else it is handed, such as the message beside it in the flash' do
    token = Card::UndoToken.from_params('action' => 'reopen', 'outcome_id' => 'o1',
                                        'message' => 'Reopened.')

    assert_equal Card::UndoToken.new(action: 'reopen', outcome_id: 'o1'), token
  end
end
