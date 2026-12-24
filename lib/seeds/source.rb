# frozen_string_literal: true

module Seeds
  # Seeds one real source: a JSON file of tickets exported from a real project, in the one format
  # every provider's exporter writes (Seeds::Exporters). This knows nothing of any provider, so a
  # new one needs an exporter and nothing here.
  #
  # The format, version 1:
  #
  #   {
  #     "format": 1,
  #     "source": { "provider": "github", "name": "owner/repo", "url": "…", "exported_at": "…" },
  #     "organisation": "Workroom", "project": "Workroom",
  #     "owner": "joel.moss",                   // creates the organisation, closes what nobody did
  #     "members": ["margaret.hamilton"],       // members beyond the people the tickets name
  #     "workflow": {
  #       "name": "Workroom issues",
  #       "statuses": [{ "name": "Needs triage", "category": "triage" },
  #                    { "name": "Done", "category": "done", "closes": "Done" }],  // board order
  #       "outcomes": [{ "name": "Done", "success": true }]
  #     },
  #     "tickets": [{
  #       "url": "…", "title": "…", "body": "…", "type": "bug|feature|chore",
  #       "status": "Done", "outcome": "Done",  // outcome only when closed
  #       "author": "joel.moss", "assignee": null, "closed_by": null,
  #       "created_at": "…", "closed_at": null,
  #       "parent": "…", "children": ["…"], "blocking": ["…"], "blocked_by": ["…"],  // snapshots
  #       "comments": [{ "author": "joel.moss", "body": "…", "created_at": "…" }]  // oldest first
  #     }]
  #   }
  #
  # People are handles; each is the user `<handle>@codaset.app`, created when missing. A status
  # also takes `colour`, else its category's. `comments` is optional, so a file exported before
  # comments were is still format 1.
  #
  # A ticket starts in its status when it was filed, and every stamp is its own: a card's age, its
  # moves and its close read as they happened at the source. Done is the exception, because filing
  # into Done is not a thing: a ticket there starts in the workflow's first status and moves to Done
  # when it closed. A closed ticket elsewhere (won't do, duplicate) closes where it stands.
  #
  # Re-seeding is safe. Each card's description ends with the ticket's URL, and a ticket whose URL
  # is already in the project is left alone, so a fresh export adds only the tickets filed since.
  # A change to a ticket already seeded is not applied; `db:seed:replant` picks those up. Comments
  # are the exception: every ticket's comments are added to its card, new or not, unless the card
  # has one by the same author, at the same moment, saying the same thing, so a fresh export brings
  # in the comments made since on every ticket. The body is in that because a source stamps to the
  # second, and one person can comment twice in one.
  class Source
    FORMAT = 1
    DIR = Rails.root.join('db/seeds/real')
    SOURCE_LINE = /Imported from (\S+)\z/

    # Every source file there is, in name order.
    def self.load_all(dir = DIR) = dir.glob('*.json').sort.each { new(JSON.parse(it.read)).seed! }

    # The reset caller supplies fresh, parsed exports and resolves provider identities. Never
    # consult development files, seed users or extra memberships on this path.
    def self.import!(exports, operator:, people:, sources: Exporters.snapshot_sources)
      validate_identities!(exports, sources:)
      Dataset.transaction(requires_new: true) do
        dataset = Dataset.create!(imported_at: Time.current)
        # Create shared projects with their default workflow before attaching the others.
        defaults, others = exports.partition do |_, data|
          !data.key?('default_workflow') || data['default_workflow'] == data.dig('workflow', 'name')
        end
        CardNumber.assign_afterwards do
          (defaults + others).each do |key, data|
            yield key if block_given?
            Snapshot.new(data, operator:, people:).load!(dataset)
          end
        end
        yield 'links between issues' if block_given?
        Links.new(exports).load!(dataset)
        # When the import ended (Dogfood::LocalChanges).
        dataset.update!(updated_at: Time.current)
        dataset
      end
    end

    def self.validate_identities!(exports, sources: Exporters.snapshot_sources)
      if exports.empty? || exports.keys.to_set != sources.keys.to_set
        raise ArgumentError, 'missing or unexpected exports'
      end

      identities = Identities.new
      exports.each { |key, data| identities.check!(sources.fetch(key), data) }
    end

    def initialize(data)
      if data['format'] != FORMAT
        raise ArgumentError, "Seed format #{data['format'].inspect} is not #{FORMAT}"
      end

      @data = data
    end

    def seed!
      check_workflow!
      seeded = cards_by_url.keys.to_set
      @data.fetch('tickets').each { seed_ticket(it) if seeded.exclude?(it.fetch('url')) }
      seed_comments
    end

    private

      # One transaction per ticket, so a ticket that fails part way leaves nothing behind: its
      # URL is not in the project, and the next run imports it whole. Its status and outcome are
      # looked up before anything is written, so a mapping that names neither fails first.
      def seed_ticket(ticket)
        created_at = Time.zone.parse(ticket.fetch('created_at'))
        closed_at = ticket['closed_at'] && Time.zone.parse(ticket['closed_at'])
        status = statuses.fetch(ticket.fetch('status'))
        # A closed ticket closes with its own outcome. An open one in a status that closes the cards
        # arriving in it is closed by that status, as a move there would close it.
        outcome = closed_at ? outcomes.fetch(ticket.fetch('outcome')) : status.closes_with_outcome
        closed_at ||= created_at if outcome
        creator = person(ticket.fetch('author'))
        closer = person(ticket['closed_by'] || @data.fetch('owner'))
        description = [ticket['body'].presence&.rstrip, "Imported from #{ticket['url']}"]

        Card.transaction do
          card = Card.create!(
            title: ticket.fetch('title'), type: ticket.fetch('type'), creator:, organisation:,
            project:, assignee: ticket['assignee'] && person(ticket['assignee']),
            description: description.compact.join("\n\n"), state: status.done? ? nil : status.id,
            created_at:, updated_at: created_at
          )
          # The rows a create, a move and a close write for themselves are stamped now, so they
          # are restamped with the ticket's own dates, in SQL: none of those callbacks should run
          # again for a date.
          # rubocop:disable Rails/SkipsModelValidations
          card.transitions.update_all(created_at:, updated_at: created_at)

          if card.current_state != status.id
            # A system move, so a status that closes the cards arriving in it does not close this
            # one itself: the outcome worked out above closes it, below.
            card.record_transition!(status.id, metadata: { actor_id: closer.id, source: 'seed' })
            moved_at = closed_at || created_at
            card.transitions.where(most_recent: true)
                .update_all(created_at: moved_at, updated_at: moved_at)
            card.update_columns(activity_at: moved_at)
          end
          next if outcome.nil?

          result = Card::Close.call(card:, actor: closer, outcome:)
          raise "Closing #{ticket['url']} failed: #{result.message}" if result.refused?

          card.update_columns(closed_at:, updated_at: closed_at, activity_at: closed_at)
          card.events.update_all(created_at: closed_at)
          # rubocop:enable Rails/SkipsModelValidations
        end
      end

      # Every ticket's comments its card lacks, in bulk and with their own stamps. Inserted rather
      # than created: nobody has a page open on seeds to signal, and a large workspace has tens of
      # thousands of comments. So the body is normalised here, as Comment would; a blank one, which
      # Comment refuses, is skipped.
      def seed_comments
        cards = cards_by_url
        existing = ::Comment.where(card_id: cards.values)
                            .pluck(:card_id, :author_id, :created_at, :body)
                            .to_set { |card, author, at, body| [card, author, stamp(at), body] }
        rows = @data.fetch('tickets').flat_map do |ticket|
          card_id = cards[ticket.fetch('url')]
          next [] if card_id.nil?

          ticket.fetch('comments', []).filter_map do |comment|
            body = ::Comment.normalize_value_for(:body, comment.fetch('body').to_s)
            created_at = Time.zone.parse(comment.fetch('created_at'))
            author_id = person(comment.fetch('author')).id
            next if body.blank? || existing.include?([card_id, author_id, stamp(created_at), body])

            { card_id:, author_id:, body:, created_at:, updated_at: created_at }
          end
        end
        # rubocop:disable-next Rails/SkipsModelValidations -- the normalising and checks are above
        rows.each_slice(1_000) { ::Comment.insert_all!(it) }
      end

      # A moment as a key, to the microsecond the database keeps.
      def stamp(time) = time.utc.iso8601(6)

      # The project's imported cards by the ticket URL their description ends with.
      def cards_by_url
        project.cards.pluck(:description, :id).each_with_object({}) do |(description, id), urls|
          url = description&.[](SOURCE_LINE, 1)
          urls[url] = id if url
        end
      end

      # Seeding reuses the workflow it made the first time, by name, and never edits it: a status
      # or an outcome added to the source's definition since is not there for its tickets. Said
      # here, before any ticket, rather than as a KeyError part way through.
      def check_workflow!
        definition = @data.fetch('workflow')
        missing = [*definition.fetch('statuses').pluck('name') - statuses.keys,
                   *definition.fetch('outcomes').pluck('name') - outcomes.keys]
        return if missing.empty?

        raise ArgumentError, "Workflow #{workflow.name.inspect} has no #{missing.join(', ')}, " \
                             'added to its definition since it was seeded: run ' \
                             '`bin/dev db:seed:replant` to seed it afresh'
      end

      def person(handle)
        @people ||= {}
        @people[handle] ||= Seeds.user(handle)
      end

      # Its members are its owner, the extra members the source names, and everyone its tickets
      # do, their comments' authors included. Found among ordinary organisations only: a source
      # named "Codaset" must not land in the one holding Codaset's templates (Organisation.codaset),
      # nor in somebody's personal one.
      def organisation
        return @organisation if @organisation

        owner = person(@data.fetch('owner'))
        @organisation = organisation_for(owner)
        handles = [@data['owner'], *@data['members'],
                   *@data['tickets'].flat_map { it.values_at('author', 'assignee', 'closed_by') },
                   *@data['tickets'].flat_map { it.fetch('comments', []).pluck('author') }]
        handles.compact.uniq.each do |handle|
          OrganisationMembership.find_or_create_by!(user: person(handle), organisation:)
        end
        @organisation
      end

      def organisation_for(owner, import_template: nil)
        Organisation.where(codaset: false, personal: false)
                    .find_or_create_by!(name: @data.fetch('organisation')) do |org|
          org.creator = owner
          org.import_template = import_template
        end
      end

      # Built from the definition rather than added to Workflow::Template::ALL, which would offer
      # it in every organisation's gallery and sync it to production.
      def workflow
        name = @data.fetch('workflow').fetch('name')
        @workflow ||= organisation.workflows.active.find_by(name:) ||
                      import_template.create_for!(organisation:)
      end

      def import_template
        definition = @data.fetch('workflow')
        Workflow::Template.new(
          key: :seed, name: definition.fetch('name'), blurb: nil, stages: [],
          statuses: definition.fetch('statuses').map do |status|
            status.symbolize_keys.merge(category: status.fetch('category').to_sym)
          end,
          outcomes: definition.fetch('outcomes').map { [it.fetch('name'), it.fetch('success')] }
        )
      end

      # A new project starts on the source's workflow alone. An existing one takes it as its
      # default and keeps the others it uses, because cards may be on them: a workflow renamed in
      # the source's config is a new workflow, and dropping the old one would take its cards off
      # every board of the project (ADR 0004).
      def project
        return @project if @project

        @project = Project.find_or_create_by!(name: @data.fetch('project'), organisation:) do |new|
          new.default_workflow = workflow
        end
        ProjectWorkflow.find_or_create_by!(project: @project, workflow:)
        @project.update!(default_workflow: workflow)
        @project
      end

      def statuses = @statuses ||= workflow.statuses.active.index_by(&:name)
      def outcomes = @outcomes ||= workflow.outcomes.active.index_by(&:name)
  end
end
