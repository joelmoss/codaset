# frozen_string_literal: true

# One object per action (ADR 0003). Every write to a card's status, closure or assignee goes
# through one of these — the board, the card page, and later the API, MCP server and CLI — so the
# rules are checked in one place and each command changes only the fields it names.
#
# A command is called with its parameters and the actor it acts for, explicitly: the API will
# call commands with no session, so nothing here reads `Current`. It answers a Result: ok, with
# any warnings, or refused with a reason. A refusal is an answer, not an error; it raises only
# for what is genuinely broken.
#
#   result = Card::Move.call(card:, to: status, actor: user)
#   result.ok?            # => false
#   result.reason.key     # => :role_required
#   result.reason.to_s    # => "Only people with the Legal role can move cards into Scheduled."
#
# Reasons and warnings are keys under `commands.messages` in config/locales/en.yml, with their
# interpolation arguments, so a caller can test the key and show the sentence.
class Command
  Message = Data.define(:key, :args) do
    def to_s = I18n.t(key, scope: 'commands.messages', **args)
  end

  Result = Data.define(:reason, :warnings) do
    def self.ok(warnings: []) = new(reason: nil, warnings:)
    def self.refused(key, **args) = new(reason: Message.new(key:, args:), warnings: [])

    def ok? = reason.nil?
    def refused? = !ok?
  end

  def self.call(...) = new(...).call

  private

    def ok(...) = Result.ok(...)
    def refused(...) = Result.refused(...)

    # A command acts only on a card its actor may see: one in an organisation they belong to,
    # which is Card.visible_to's rule.
    def visible?(card, actor) = actor.organisation_ids.include?(card.organisation_id)
end
