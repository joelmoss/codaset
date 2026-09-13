# frozen_string_literal: true

# Makes a form submit only what the user actually changed.
#
# `form_with model: @card` submits every field it rendered, and `assign_attributes` writes every
# one of them. So a form is not an edit — it is a full overwrite with whatever the page happened to
# be showing when it loaded. Two people with the same card open lose each other's work without
# either of them touching the same field:
#
#   T0   B opens the edit form            title = "Old"
#   T1   A changes the title              title = "New"
#   T2   B edits only the description     B's form still carries title = "Old"
#   T3   B submits                        A's edit is gone, silently
#
# The fix is to say what "unchanged" means. The form embeds the values it was rendered with under
# `_baseline`, and on write every submitted value still equal to its baseline is dropped:
#
#   **unchanged means "no opinion", not "set it to this".**
#
# What survives is a per-field last-write-wins, where two people editing different fields do not
# conflict at all. That is also why there is no `lock_version` — record-level locking would reject
# exactly the concurrent writes that are safe, and it does not bump on `transition_to!` anyway, so
# it would be blind to the most common concurrent write on this model.
#
# `state` gets the same protection, and that case is worse than the title one: a stale state select
# would revert someone else's transition *and append a real transition row to do it*, so the audit
# trail would record a move nobody made.
#
# Server-side, so it works with JavaScript off. A request with no `_baseline` behaves exactly as it
# did before — this is additive, and an old cached form still submits.
module ControllerConcerns::FieldLevelWrites
  extend ActiveSupport::Concern

  private

    # Drops every permitted attribute whose submitted value still matches what the form was
    # rendered with.
    #
    # Compared as strings on both sides, because the wire has no types: a nil `assignee_id` renders
    # as "" and comes back as "", an integer-backed enum renders as "bug", and a duplicate
    # `project_id` (the hidden blank before the select) has already been collapsed last-wins by
    # Rack before it reaches here.
    def baseline_filtered(attributes)
      baseline = params.dig(resource_name, :_baseline)
      # Shape-checked, not just presence-checked. `_baseline` is client-supplied, and `card[
      # _baseline]=x` arrives as a non-blank String — past a `.blank?` guard, into `.key?`, and out
      # as a NoMethodError 500. A body that is not the shape we asked for means no baseline, which
      # is the same as not sending one: every field counts as changed.
      return attributes if !baseline.respond_to?(:key?) || baseline.blank?

      unchanged = attributes.keys.select do |key|
        baseline.key?(key) && baseline[key].to_s == attributes[key].to_s
      end

      attributes.except(*unchanged)
    end
end
