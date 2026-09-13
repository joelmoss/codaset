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
  #   Card.visible_to(user):                        publishes to:
  #   ─────────────────────────────────────         ──────────────────────────
  #   1.  organisation_id IN user's orgs        ⟺   cards:org:<organisation_id>
  #   2A. organisation_id IS NULL AND creator   ⟺   cards:user:<creator_id>
  #   2B. organisation_id IS NULL AND assignee  ⟺   cards:user:<assignee_id>
  #
  #                          ┌─ has an organisation? ─┐
  #                        yes                        no
  #                          │                         │
  #                 cards:org:<org_id>          cards:user:<creator_id>
  #                          │                  cards:user:<assignee_id>
  #              (the assignee gets NOTHING           (and nobody else)
  #               extra here — rule 1 is the
  #               only door into an org card)
  #
  # Note the asymmetry that makes this correct: a card WITH an organisation publishes only to the
  # org stream, even when it has an assignee, because visible_to does not grant an assignee access
  # to an org card in an org they do not belong to. Only orphans route by person.
  #
  # ## Why these take an attribute hash, not a record
  #
  # A write has to notify the people who could see the card *before* it changed as well as those
  # who can see it now. Reassign an orphan from Alice to Bob and Bob's stream is obvious; Alice's
  # is the one that gets forgotten, and then the card sits on her board forever, 404ing when she
  # clicks it. Taking a plain hash means `Sync::Buffer` can pass both the before and after
  # snapshots through the same function, and the union is right by construction rather than by
  # someone remembering to list a column.
  module Streams
    class << self
      # Streams that decide whether a card appears in a *collection* (the board). This is the half
      # that must mirror visible_to.
      def collection_for(attributes)
        organisation_id = fetch(attributes, :organisation_id)
        return [for_organisation_board(organisation_id)] if organisation_id.present?

        [fetch(attributes, :creator_id), fetch(attributes, :assignee_id)]
          .compact_blank.uniq.map { |user_id| "cards:user:#{user_id}" }
      end

      # The card's own stream, which its detail page subscribes to.
      def for_record(card_id) = "card:#{card_id}"

      # One organisation's slice of the board. Named on its own because presence needs it: it is
      # the largest thing on this page that every viewer agrees on. See Views::Cards::Index.
      def for_organisation_board(organisation_id) = "cards:org:#{organisation_id}"

      # Organisations and projects get their own streams rather than bumping the streams of every
      # card they contain. A card detail page renders its organisation's and project's *names*, so
      # a rename really does make every one of those pages stale — but fanning that out through the
      # cards would mean one XADD per card, and an organisation with ten thousand cards would pay
      # ten thousand of them to change one word.
      #
      # One stream per container, subscribed to by the pages that render its name, is the same
      # shape as everything else here: the write costs one entry regardless of how much depends
      # on it, and each reader refetches only what it actually shows.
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

      # What a board subscribes to. The dual of collection_for: a user reaches org streams for
      # every organisation they belong to, plus their own personal stream for orphans.
      def for_user(user)
        user.organisation_ids.map { |id| for_organisation_board(id) } << "cards:user:#{user.id}"
      end
    end

    def self.fetch(attributes, key)
      attributes[key] || attributes[key.to_s]
    end
    private_class_method :fetch
  end
end
