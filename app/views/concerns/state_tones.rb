# frozen_string_literal: true

# Shared mapping from a status's category to its badge tone, used by every place that renders a
# status (the card list, the card show page and the board). Lives here so the palette has a single
# home and cannot drift between callers.
#
# Keyed on the category, not the status. Statuses are per-workflow data with editable names, so
# there is no fixed set of them to colour by; the category is the part that means the same thing
# in every workflow.
#
# Closed is not a tone. A card is closed *and* in a status, so it gets its own badge alongside this
# one rather than replacing it.
module ViewConcerns::StateTones
  CATEGORY_TONES = {
    'triage' => :neutral,
    'not_started' => :blue,
    'in_progress' => :amber,
    'waiting' => :slate,
    'done' => :green
  }.freeze

  def tone_for(category) = CATEGORY_TONES.fetch(category.to_s, :neutral)
end
