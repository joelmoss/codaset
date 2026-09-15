# frozen_string_literal: true

# Shared mapping from a card's lane to its badge tone, used by every place that renders a state
# badge (the card list and the card show page). Lives here so the palette has a single home and
# cannot drift between callers.
#
# Keyed on the lane alone. A card's position is a pipeline plus a lane, and the pipelines are
# per-project data with editable names — there is no fixed set of them to colour by, and a colour
# that changed when somebody renamed a pipeline would mean nothing anyway. The lane is the part
# that is the same everywhere: `doing` means the same thing in every project.
#
# Closed is not a tone. A card is closed *and* somewhere, so it gets its own badge alongside this
# one rather than replacing it.
module ViewConcerns::StateTones
  LANE_TONES = {
    'triage' => :neutral,
    'todo' => :blue,
    'doing' => :amber,
    'done' => :green,
    'paused' => :slate
  }.freeze

  def tone_for(lane) = LANE_TONES.fetch(lane, :neutral)
end
