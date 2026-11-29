# frozen_string_literal: true

module Sync
  # Stream names, derived as the exact dual of Card.visible_to.
  #
  #   a card publishes to  ⟺  the users who may see it subscribe to
  #
  # Get that wrong in either direction and you leak a card or silently stop delivering one, so the
  # two halves are tested against `visible_to` itself rather than against each other — see
  # test/models/sync/streams_test.rb.
  #
  #   Card.visible_to(user):                    publishes to:
  #   ─────────────────────────────────         ──────────────────────────
  #   organisation_id IN user's orgs        ⟺   cards:org:<organisation_id>
  #
  # One rule, because every card has exactly one organisation — a card nobody filed is in its
  # creator's personal one, which routes like any other. Note what is NOT here: a card publishes
  # to its organisation's stream and nowhere else, even when it has an assignee, because
  # `visible_to` does not grant an assignee access to a card in an org they do not belong to.
  # Adding an assignee stream would deliver cards the reader is not allowed to open.
  #
  # ## Why these take an attribute hash, not a record
  #
  # A write has to notify the people who could see the card *before* it changed as well as those
  # who can see it now. A card's organisation is fixed at creation, so today the before and after
  # sets are equal for a move — but the project on a card page's stream set is not, and neither is
  # the card's own id on a destroy. Taking a plain hash means `Sync::Buffer` passes both snapshots
  # through the same function and the union is right by construction rather than by someone
  # remembering to list a column.
  module Streams
    class << self
      # Streams that decide whether a card appears in a *collection* (the board). This is the half
      # that must mirror visible_to.
      def collection_for(attributes)
        organisation_id = fetch(attributes, :organisation_id)
        return [] if organisation_id.blank?

        [for_organisation_board(organisation_id)]
      end

      # The card's own stream, which its detail page subscribes to.
      def for_record(card_id) = "card:#{card_id}"

      # One organisation's slice of the board.
      def for_organisation_board(organisation_id) = "cards:org:#{organisation_id}"

      # Organisations and projects get their own streams rather than bumping the streams of every
      # card they contain. A card detail page renders its organisation's and project's *names*, so
      # a rename really does make every one of those pages stale — but fanning that out through the
      # cards would mean one XADD per card, and an organisation with ten thousand cards would pay
      # ten thousand of them to change one word.
      #
      # One stream per container, subscribed to by the pages that render its name, is the same
      # shape as everything else here: the write costs one entry regardless of how much depends
      # on it, and each reader refetches only what it actually shows. Boards are the exception:
      # Sync::BoardChannel takes no parameters, so a project signals its organisation's board
      # stream as well (Project#sync_streams).
      def for_organisation(organisation_id) = "org:#{organisation_id}"
      def for_project(project_id) = "project:#{project_id}"

      # Everything a card's detail page depends on: the card, and the containers whose names it
      # renders.
      def for_card_page(card)
        for_card_page_ids(card.id, card.organisation_id, card.project_id)
      end

      # The same set from bare ids, for the controller — which has to name these streams *before*
      # loading the card, so it reads the three ids on their own first. See
      # ControllerConcerns::SyncFragment for why the head read cannot come after the data.
      def for_card_page_ids(card_id, organisation_id, project_id)
        names = [for_record(card_id)]
        names << for_organisation(organisation_id) if organisation_id.present?
        names << for_project(project_id) if project_id.present?
        names
      end

      # Everything a write to this card must bump. Pass both snapshots so a card moving between
      # tenants — or between people — notifies the side it left as well as the side it joined.
      def for_write(before:, after: nil)
        streams = collection_for(before)
        streams |= collection_for(after) if after.present?

        card_id = fetch(after || before, :id)
        streams |= [for_record(card_id)] if card_id.present?
        streams
      end

      # What a board subscribes to. The dual of collection_for: one stream per organisation the
      # user belongs to, their personal one included — it is an organisation like any other.
      def for_user(user)
        user.organisation_ids.map { |id| for_organisation_board(id) }
      end
    end

    def self.fetch(attributes, key)
      attributes[key] || attributes[key.to_s]
    end
    private_class_method :fetch
  end
end
