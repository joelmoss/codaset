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
  # That is the *collection* rule. A write also bumps streams that carry no card at all — its own
  # (`card:<id>`) and, when it changes a blocking-limited column's count, that column's occupancy
  # (`for_occupancy`) — which only card pages subscribe to, derived from a card the viewer may open.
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

      # How many open cards of one project stand in one status, for a status whose card limit
      # blocks — what a card page's panel judges a move into it by. Per project because the limit
      # counts one project's cards (Card.counted_with); a card with no project counts with the
      # others in its organisation that have none, and a status id already names its organisation.
      # See Card::OccupancySignals for the writes that signal it.
      def for_occupancy(status_id, project_id) = "occupancy:#{project_id || 'none'}:#{status_id}"

      # Any write to a child of this card. Its page lists them all, so it takes one stream for the
      # lot rather than one for each.
      def for_children(parent_id) = "children:#{parent_id}"

      # Everything a card's detail page depends on: the card, its parent and children, the
      # containers whose names it renders, and the occupancy its panel judges moves by.
      def for_card_page(card)
        for_card_page_ids(card.id, card.organisation_id, card.parent_id, card.project_id)
      end

      # The same set from bare ids, for the controller — which has to name these streams *before*
      # loading the card, so it reads the four ids on their own first. See
      # ControllerConcerns::SyncFragment for why the head read cannot come after the data.
      #
      # The panel refuses a move into a full status whose limit blocks, so the page also depends
      # on the occupancy of each such status in the card's workflow — not on the board stream,
      # which every drop bumps. Only those statuses: a page refetches when a card enters or leaves
      # one, and on no other drop. Which statuses those are is read here, by one query, and changes
      # with the workflow (an edit signals the organisation stream) or the card's own workflow
      # (its own stream); either refetch brings new head keys, and `<sync-stream>` re-subscribes so
      # the channel derives the new set. The subscription params stay `{ card_id }` throughout.
      #
      # Each card it blocks, is blocked by or is related to is listed with its title, status and
      # project, and whether it is closed, so each one's own stream counts. A link added or removed
      # signals this card's.
      #
      # A child's number includes its project code. Its blocker count also changes when a blocker
      # closes or reopens, even outside this family. Link changes signal `for_children` directly.
      def for_card_page_ids(card_id, organisation_id, parent_id, project_id)
        names = [for_record(card_id), for_children(card_id)]
        names << for_record(parent_id) if parent_id.present?
        names << for_organisation(organisation_id) if organisation_id.present?
        names << for_project(project_id) if project_id.present?
        names |= child_streams(card_id)
        names |= linked_card_streams(card_id)
        names + limited_status_ids(card_id).map { for_occupancy(it, project_id) }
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
        # A cable connection can subscribe again after a membership change with the same User
        # instance. Read through the relation rather than its cached association ids.
        OrganisationMembership.where(user_id: user.id).pluck(:organisation_id).map do |id|
          for_organisation_board(id)
        end
      end
    end

    def self.fetch(attributes, key)
      attributes[key] || attributes[key.to_s]
    end
    private_class_method :fetch

    # Include children without a project and children without blockers. A closed blocker belongs
    # here too: reopening it changes the count just as closing it did.
    def self.child_streams(card_id)
      pairs = ::Card.where(parent_id: card_id).left_joins(:blocker_links).distinct
                    .order(:project_id, 'card_dependencies.blocker_id')
                    .pluck('card_dependencies.blocker_id', :project_id)
      pairs.filter_map(&:last).uniq.map { for_project(it) } +
        pairs.filter_map(&:first).uniq.map { for_record(it) }
    end
    private_class_method :child_streams

    def self.linked_card_streams(card_id)
      links = ::CardDependency.where(blocker_id: card_id)
                              .or(::CardDependency.where(blocked_id: card_id))
      ids = links.order(:id).pluck(:blocker_id, :blocked_id).flatten.uniq - [card_id]
      ids |= ::CardRelation.of(card_id).order(:id).pluck(:first_id, :second_id).flatten - [card_id]
      return [] if ids.empty?

      projects = ::Card.where(id: ids).where.not(project_id: nil).distinct.order(:project_id)
                       .pluck(:project_id)
      # Deleting this card says which of the cards it blocks would then be free, which their other
      # blockers decide.
      blocked = ::CardDependency.where(blocker_id: card_id).select(:blocked_id)
      ids |= ::CardDependency.where(blocked_id: blocked).distinct.order(:blocker_id)
                             .pluck(:blocker_id) - [card_id]
      ids.map { for_record(it) } + projects.map { for_project(it) }
    end
    private_class_method :linked_card_streams

    # The live statuses whose limit blocks, of the workflow the card's current status belongs to.
    # From the card id alone, in one query, because the controller has not loaded the card yet.
    def self.limited_status_ids(card_id)
      current = ::Transition.most_recent.where(stateable_type: 'Card', stateable_id: card_id)
                            .select(Arel.sql('to_state::uuid'))
      ::Status.active.limit_blocks
              .where(workflow_id: ::Status.where(id: current).select(:workflow_id))
              .order(:position, :id).pluck(:id)
    end
    private_class_method :limited_status_ids
  end
end
