# frozen_string_literal: true

module Sync
  # A record's attributes either side of one write, resolved to a single reading.
  #
  # `Syncable#sync_streams` is handed both snapshots, because the streams a write must bump are the
  # union of the ones it left and the ones it joined — see Sync::Streams. An override naming a
  # stream of its own wants neither of those: it wants one id, and to not care that the pair exists.
  # Without this it has to know that the after value wins over the before one — which Project,
  # Organisation and Pipeline each restated inline, hardcoded to the string keys
  # `record.attributes` produces. Reading either key kind is new here, so a snapshot built by hand
  # in a test reads the same as one built from a record.
  #
  #   snapshot[:project_id]   # => the value after the write, falling back to the one before it
  #
  # `after` is nil on destroy, which is the case the fallback exists for.
  Snapshot = Data.define(:before, :after) do
    # The after value, falling back to the before one — so a record that moved names where it went,
    # and a destroyed record still names where it was.
    def [](key) = fetch(after, key) || fetch(before, key)

    private

      def fetch(attributes, key) = attributes && (attributes[key] || attributes[key.to_s])
  end
end
