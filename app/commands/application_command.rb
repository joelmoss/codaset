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
#
# NOTE: written for #85 before #84's command base landed. The result shape follows #84's issue
# (`ok`, or refused with a reason key from config/locales/en.yml, plus any warnings), so the two
# should reconcile into one class.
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
end
