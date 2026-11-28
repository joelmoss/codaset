# frozen_string_literal: true

# What Card::Undo needs to take back a move, relocation, close or reopen (ADR 0004), carried from
# the action to the undo bar and back: CardsController builds one after the action, the flash or
# the bar's hidden fields carry it as strings (`to_params`), and the undo reads it back
# (`from_params`) and hands it to Card::Undo as keywords (`to_h`).
#
# It holds no authority. Card::Undo checks every field against the card as it is now, through the
# same rules, so a stale or edited token can do no more than the person could do by hand.
Card::UndoToken = Data.define(:action, :transition_id, :status_id, :reopen, :outcome_id,
                              :project_id, :moved_project_id) do
  # The fields as a form or the flash names them, and so all CardsController#undo permits.
  def self.fields = members.map(&:to_s)

  # From the flash or the posted form: string keys, string values, anything else ignored. A blank
  # field is none — for `project_id` and `moved_project_id`, no project.
  def self.from_params(params)
    values = params.to_h.stringify_keys.slice(*fields).transform_values(&:presence)
    reopen = ActiveModel::Type::Boolean.new.cast(values['reopen']) || false
    new(**values.symbolize_keys, action: values['action'].to_s, reopen:)
  end

  def initialize(action:, transition_id: nil, status_id: nil, reopen: false, outcome_id: nil,
                 project_id: nil, moved_project_id: nil)
    super
  end

  # String keys, with what it does not carry left out, for the flash and the bar's hidden fields.
  def to_params = to_h.transform_keys(&:to_s).compact
end
