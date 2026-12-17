# frozen_string_literal: true

module Seeds
  # A fresh snapshot shares Source's workflow and project construction. Unlike development seeds,
  # each ticket and comment is new, even when its URL or text matches something already loaded.
  class Source::Snapshot < Source
    def initialize(data, operator:, people:)
      super(data)
      @provider = data.fetch('source').fetch('provider')
      @scope = data.fetch('source').fetch('name').downcase
      @operator = operator
      @resolve = people
      @people = {}
    end

    def load!(dataset)
      @organisation = organisation_for(@operator, import_template:)
      enrol(@operator)
      check_workflow!
      if @data.key?('projects')
        @projects = shared_projects
      else
        project
      end
      @data.fetch('tickets').each { load_ticket(dataset, it) }
    end

    private

      attr_reader :organisation

      def shared_projects
        default = organisation.workflows.active.find_by!(name: @data.fetch('default_workflow'))
        @data.fetch('projects').index_with do |name|
          shared = Project.find_or_create_by!(organisation:, name:) do |new_project|
            new_project.default_workflow = default
          end
          ProjectWorkflow.find_or_create_by!(project: shared, workflow:)
          shared
        end
      end

      def project_for(ticket)
        return project if !@projects

        name = ticket.fetch('project')
        @projects.fetch(name) if name
      end

      def enrol(user)
        OrganisationMembership.find_or_create_by!(user:, organisation:)
        user
      end

      def person(handle)
        @people[handle] ||= enrol(@resolve.call(@provider, handle))
      end

      def assignee(ticket)
        owners = ticket.fetch('owners') { [ticket['assignee']] }.compact_blank.map { person(it) }
        return @operator if owners.include?(@operator)

        owners.min_by(&:email_address)
      end

      def load_ticket(dataset, ticket)
        status = statuses.fetch(ticket.fetch('status'))
        created = Time.zone.iso8601(ticket.fetch('created_at'))
        updated = timestamp(ticket, 'updated_at')
        closed = timestamp(ticket,
                           ticket.key?('source_closed_at') ? 'source_closed_at' : 'closed_at')
        outcome = ticket['outcome'] && outcomes.fetch(ticket['outcome'])
        card = Card.create!(
          organisation:, project: project_for(ticket), starting_workflow_id: workflow.id,
          state: status.id,
          title: ticket.fetch('title'), type: ticket.fetch('type'), description: ticket['body'],
          creator: person(ticket.fetch('author')),
          assignee: assignee(ticket),
          created_at: created, updated_at: updated || created, outcome:,
          closed_at: outcome && (closed || dataset.imported_at),
          closed_at_unknown: outcome.present? && closed.nil?,
          closed_by: ticket['closed_by'] && person(ticket['closed_by'])
        )
        card.create_source!(
          dataset:, provider: @provider, scope: @scope, external_id: ticket.fetch('external_id'),
          url: ticket.fetch('url'), source_created_at: created, source_updated_at: updated,
          source_closed_at: closed, source_closed_by: card.closed_by, initial_status: status.label
        )
        ticket.fetch('comments').each { load_comment(card, it) }
      end

      def timestamp(record, key) = record[key] && Time.zone.iso8601(record[key])

      def load_comment(card, comment)
        created = Time.zone.iso8601(comment.fetch('created_at'))
        updated = timestamp(comment, 'updated_at')
        edited = timestamp(comment, 'edited_at')
        card.comments.create!(
          author: person(comment.fetch('author')), body: comment.fetch('body'),
          created_at: created, updated_at: updated || created, edited_at: edited,
          source_id: comment.fetch('external_id'),
          source_updated_at: updated, source_edited_at: edited
        )
      end
  end
end
