# frozen_string_literal: true

module Dogfood
  # Match the stored placement and discussion of each scoped ticket, including when two
  # workflows use the same status name. Archive state exists only in the export.
  class Verification
    def initialize(exports)
      @exports = exports
      @projects = Hash.new(0)
      @workflows = Hash.new(0)
      @archives = Hash.new(0)
      @closed = 0
      @comments = 0
    end

    def check!(dataset)
      organisations = Organisation.where(codaset: false, personal: false)
      raise Snapshot::Invalid if organisations.count != 2 || Dataset.current != dataset

      Project.where(organisation: organisations).pluck(:name).each { @projects[it] = 0 }
      workflows = Workflow.where(organisation: organisations)
      workflows.pluck(:name).each { @workflows[it] = 0 }
      raise Snapshot::Invalid if @projects.size != 12 || @workflows.size != 3

      statuses = Status.joins(:workflow).where(workflow: workflows)
      @statuses = statuses.pluck('workflows.name', 'statuses.name').index_with(0)
      cards = placements(dataset)
      comments = Comment.group(:card_id).pluck(:card_id, 'array_agg(source_id)').to_h
      @exports.each_value do |data|
        expected_workflow = data.fetch('workflow').fetch('name')
        data.fetch('tickets').each do |ticket|
          key = [data.dig('source', 'name'), ticket.fetch('external_id').to_s]
          id, project, workflow, status, outcome = cards.delete(key)
          destination = ticket.fetch('project', data['project'])
          expected = [destination, expected_workflow, ticket.fetch('status'), ticket['outcome']]
          raise Snapshot::Invalid if !id || [project, workflow, status, outcome] != expected

          ids = ticket.fetch('comments').pluck('external_id').map(&:to_s)
          raise Snapshot::Invalid if (comments.delete(id) || []).sort != ids.sort

          @comments += ids.size
          @projects[project] += 1
          @workflows[workflow] += 1
          @statuses[[workflow, status]] += 1
          @archives[ticket['archived']] += 1 if ticket.key?('archived')
          @closed += 1 if outcome
        end
      end
      raise Snapshot::Invalid if cards.any? || comments.any? || Card.count != @workflows.values.sum

      @links = Seeds::Source::Links.new(@exports).tap(&:verify!)
    end

    def report(output)
      @exports.each do |key, data|
        tickets = data.fetch('tickets')
        comments = tickets.sum { it.fetch('comments').size }
        output.puts "source #{key}: cards=#{tickets.size}, comments=#{comments}"
      end
      @links.counts.each do |repository, (parents, children, blocks)|
        output.puts "links #{repository}: parents=#{parents}, children=#{children}, " \
                    "dependencies=#{blocks}"
      end
      @projects.each { |name, count| output.puts "project #{name}: #{count}" if name }
      output.puts "No project: #{@projects[nil]}"
      @workflows.each { |name, count| output.puts "workflow #{name}: #{count}" }
      @statuses.each do |(workflow, name), count|
        output.puts "status #{workflow} / #{name}: #{count}"
      end
      output.puts "Shortcut archived: #{@archives[true]}, not archived: #{@archives[false]}"
      total = @workflows.values.sum
      output.puts "open: #{total - @closed}, closed: #{@closed}"
      if @projects[nil].positive?
        warn "Warning: #{@projects[nil]} without a recognised Technical Area; left projectless"
      end
      output.puts 'Verified 2 organisations, 12 projects, 3 workflows; ' \
                  "cards=#{total}, comments=#{@comments}"
    end

    private

      def placements(dataset)
        Card.with_current_status.joins(:source).left_joins(:project, :outcome)
            .joins('JOIN workflows ON workflows.id = statuses.workflow_id')
            .where(card_sources: { dataset_id: dataset.id })
            .pluck('card_sources.scope', 'card_sources.external_id', 'cards.id', 'projects.name',
                   'workflows.name', 'statuses.name', 'outcomes.name')
            .to_h { |scope, number, *values| [[scope, number], values] }
      end
  end
end
