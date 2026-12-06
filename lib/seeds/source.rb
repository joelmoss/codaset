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
  #       "created_at": "…", "closed_at": null
  #     }]
  #   }
  #
  # People are handles; each is the user `<handle>@codaset.app`, created when missing. A status
  # also takes `colour`, else its category's.
  #
  # A ticket starts in its status when it was filed, and every stamp is its own: a card's age, its
  # moves and its close read as they happened at the source. Done is the exception, because filing
  # into Done is not a thing: a ticket there starts in the workflow's first status and moves to Done
  # when it closed. A closed ticket elsewhere (won't do, duplicate) closes where it stands.
  #
  # Re-seeding is safe. Each card's description ends with the ticket's URL, and a ticket whose URL
  # is already in the project is left alone, so a fresh export adds only the tickets filed since.
  # A change to a ticket already seeded is not applied; `db:seed:replant` picks those up.
  class Source
    FORMAT = 1
    DIR = Rails.root.join('db/seeds/real')
    SOURCE_LINE = /Imported from (\S+)\z/

    # Every source file there is, in name order.
    def self.load_all(dir = DIR) = dir.glob('*.json').sort.each { new(JSON.parse(it.read)).seed! }

    def initialize(data)
      if data['format'] != FORMAT
        raise ArgumentError, "Seed format #{data['format'].inspect} is not #{FORMAT}"
      end

      @data = data
    end

    def seed!
      check_workflow!
      seeded = project.cards.pluck(:description).filter_map { it&.[](SOURCE_LINE, 1) }.to_set
      @data.fetch('tickets').each { seed_ticket(it) if seeded.exclude?(it.fetch('url')) }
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
          end
          next if outcome.nil?

          result = Card::Close.call(card:, actor: closer, outcome:)
          raise "Closing #{ticket['url']} failed: #{result.message}" if result.refused?

          card.update_columns(closed_at:, updated_at: closed_at)
          card.events.update_all(created_at: closed_at)
          # rubocop:enable Rails/SkipsModelValidations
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

      # Its members are its owner, the extra members the source names, and everyone its tickets do.
      # Found among ordinary organisations only: a source named "Codaset" must not land in the one
      # holding Codaset's templates (Organisation.codaset), nor in somebody's personal one.
      def organisation
        return @organisation if @organisation

        owner = person(@data.fetch('owner'))
        @organisation = Organisation.where(codaset: false, personal: false)
                                    .find_or_create_by!(name: @data.fetch('organisation')) do |org|
          org.creator = owner
        end
        handles = [@data['owner'], *@data['members'],
                   *@data['tickets'].flat_map { it.values_at('author', 'assignee', 'closed_by') }]
        handles.compact.uniq.each do |handle|
          OrganisationMembership.find_or_create_by!(user: person(handle), organisation:)
        end
        @organisation
      end

      # Built from the definition rather than added to Workflow::Template::ALL, which would offer
      # it in every organisation's gallery and sync it to production.
      def workflow
        @workflow ||= begin
          definition = @data.fetch('workflow')
          Workflow.find_by(organisation:, name: definition.fetch('name'), archived_at: nil) ||
            Workflow::Template.new(
              key: :seed, name: definition.fetch('name'), blurb: nil, stages: [],
              statuses: definition.fetch('statuses').map do |status|
                status.symbolize_keys.merge(category: status.fetch('category').to_sym)
              end,
              outcomes: definition.fetch('outcomes').map { [it.fetch('name'), it.fetch('success')] }
            ).create_for!(organisation:)
        end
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
