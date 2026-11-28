# frozen_string_literal: true

require 'test_helper'

# What an undo bar carries from the action it offers to take back to Card::Undo: written into the
# flash or the bar's hidden fields as strings, and read back from them.
class Card::UndoTokenTest < ActiveSupport::TestCase
  test 'survives the round trip through a form or the flash' do
    token = Card::UndoToken.new(action: 'relocate', status_id: 's1', project_id: 'p1',
                                moved_project_id: nil, transition_id: 't1', reopen: true)

    assert_equal token, Card::UndoToken.from_params(token.to_params)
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
