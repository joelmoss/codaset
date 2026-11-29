# frozen_string_literal: true

# One object per action (ADR 0003). The web app, and later the API, MCP server and CLI, all call
# the same commands, and nothing writes through a controller's `update(params)`. Each command
# changes only the fields it names.
#
#   result = Workflows::RenameStatus.call(workflow:, actor:, status_id:, name: 'Building')
#   result.ok?       # => true, or false when refused
#   result.reason    # => a locale key under `commands.refused`, when refused
#   result.message   # => the reason, translated
#   result.warnings  # => [[key, interpolations], ...] to show, keyed under `commands.warnings`
#   result.value     # => whatever `perform` returned
#
# A subclass declares its parameters as Literal props and implements `perform`, which runs in a
# transaction. It refuses with `refuse!(key, **interpolations)`, which rolls the transaction back,
# and adds warnings with `warn!`.
class ApplicationCommand
  extend Literal::Properties

  Result = Data.define(:reason, :interpolations, :warnings, :value) do
    def ok? = reason.nil?
    def refused? = !ok?
    def message = reason && I18n.t(reason, scope: 'commands.refused', **interpolations)

    def warning_messages
      warnings.map do |key, interpolations|
        I18n.t(key, scope: 'commands.warnings', **interpolations)
      end
    end
  end

  class Refused < StandardError
    attr_reader :reason, :interpolations

    def initialize(reason, interpolations)
      @reason = reason
      @interpolations = interpolations
      super(reason.to_s)
    end
  end

  def self.call(...) = new(...).call

  def call
    @warnings = []
    value = ApplicationRecord.transaction { run }
    Result.new(reason: nil, interpolations: {}, warnings: @warnings, value:)
  rescue Refused => e
    Result.new(reason: e.reason, interpolations: e.interpolations, warnings: [], value: nil)
  end

  private

    # What runs inside the transaction. A family of commands wraps `perform` here with what every
    # one of them does — see Workflows::Command.
    def run = perform

    def perform = raise(NotImplementedError, "#{self.class} must implement #perform")

    def refuse!(reason, **interpolations) = raise(Refused.new(reason, interpolations))

    def warn!(key, **interpolations) = @warnings << [key, interpolations]

    # May the command's actor change the organisation's workflows (Organisation#manages_workflows?)?
    # A nil actor is Codaset itself, which always may. Only for commands with an `actor` prop.
    def manages_workflows?(organisation) = @actor.nil? || organisation.manages_workflows?(@actor)

    # The one lock order every command that writes cards keeps: the statuses it touches before any
    # card, and those in id order. Card::Move renumbers a column that may hold a card another
    # writer is moving out, so two moves that cross must take turns on both columns rather than
    # each holding one; Card::Relocate, Card::Undo and Workflows::DeleteStatus keep the same order
    # so none of them can invert it. NO KEY UPDATE serialises writers to a column without blocking
    # anything that merely references the status.
    def lock_statuses!(*statuses)
      statuses.compact.uniq(&:id).sort_by(&:id).each { it.lock!('FOR NO KEY UPDATE') }
    end
end
