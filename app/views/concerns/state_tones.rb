# frozen_string_literal: true

# Shared mapping from a workflow state to its badge tone, used by every place that renders a state
# badge (the card list and the card show page). Lives here so the tone palette and the
# phase-prefix logic have a single home and can't drift between callers.
module ViewConcerns::StateTones
  PHASE_TONES = {
    'triage' => :neutral,
    'plan' => :amber,
    'dev' => :blue,
    'qa' => :violet,
    'deploy' => :teal,
    'paused' => :slate,
    'closed' => :green
  }.freeze

  # Paused lanes (e.g. dev:paused) get their own tone; every other state keys off its phase prefix
  # (triage/plan/dev/qa/deploy/closed). Unknown states fall back to neutral.
  def tone_for(state)
    key = state.end_with?(':paused') ? 'paused' : state.split(':').first
    PHASE_TONES.fetch(key, :neutral)
  end
end
