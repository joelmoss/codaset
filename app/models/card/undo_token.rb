# frozen_string_literal: true

# What Card::Undo needs to take back a move, relocation, close or reopen (ADR 0004), carried from
# the action to the undo bar and back: the command builds one in its transaction and answers it as
# its result's value, the flash or the bar's hidden fields carry it as strings (`to_params`), and
# the undo reads it back (`from_params`) and hands it to Card::Undo as keywords (`to_h`).
#
# `seq` is the card's history number as the action left it (ADR 0005): Card::Undo takes the action
# back only while the card's is unchanged. The rest is where to go back to — `status_id`,
# `project_id` (nil for none), `outcome_id` for a reopen's close — and `reopen` for a move that
# closed the card on arrival.
#
# It holds no authority. Card::Undo checks every field against the card as it is now, through the
# same rules, so a stale or edited token can do no more than the person could do by hand.
Card::UndoToken = Data.define(:action, :seq, :status_id, :reopen, :outcome_id, :project_id) do
  # The fields as a form or the flash names them, and so all that
  # ControllerConcerns::CardCommandParams permits.
  def self.fields = members.map(&:to_s)

  # From the flash or the posted form: string keys, string values, anything else ignored. A blank
  # field is none — for `project_id`, no project — and a `seq` that is not a number is none, which
  # Card::Undo refuses as stale.
  def self.from_params(params)
    values = params.to_h.stringify_keys.slice(*fields).transform_values(&:presence)
    reopen = ActiveModel::Type::Boolean.new.cast(values['reopen']) || false
    seq = values['seq'] && Integer(values['seq'].to_s, 10, exception: false)
    new(**values.symbolize_keys, action: values['action'].to_s, reopen:, seq:)
  end

  def initialize(action:, seq: nil, status_id: nil, reopen: false, outcome_id: nil,
                 project_id: nil)
    super
  end

  # String keys, with what it does not carry left out, for the flash and the bar's hidden fields.
  def to_params = to_h.transform_keys(&:to_s).compact
end
