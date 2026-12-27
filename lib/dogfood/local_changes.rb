# frozen_string_literal: true

module Dogfood
  # What people have done in Codaset since the import, which replacing the dataset would lose. It
  # names cards by reference or number and says what changed, never their text.
  class LocalChanges
    # Neither leaves a trace, so nothing listed is not quite nothing done.
    UNSEEN = 'Not listed: a new order of a parent’s children, and deleted cards that had no number.'

    def initialize(dataset)
      # When the import ended. Its cards have their sources' own dates, so a later one is ours. An
      # import from before this was recorded ended with its last card.
      @since = [dataset.updated_at, CardSource.where(dataset:).maximum(:created_at)].compact.max
    end

    def report(output)
      cards.each { |card, what| output.puts "#{name(card)}: #{what.uniq.sort.join(', ')}" }
      output.puts "deleted: #{deleted.join(', ')}" if deleted.any?
      others.each { |what, count| output.puts "#{what}: #{count}" if count.positive? }
      output.puts "#{cards.size + deleted.size} cards changed in Codaset since #{@since.iso8601}",
                  UNSEEN
    end

    private

      def cards
        @cards ||= begin
          by_id = Hash.new { |all, id| all[id] = [] }
          changes.each { |what, ids| ids.each { by_id[it] << what } }
          Card.with_number.preload(:source).where(id: by_id.keys).index_with { by_id.fetch(it.id) }
        end
      end

      def changes
        moves = Transition.where(stateable_type: 'Card', most_recent: true).where('sort_key > 1')
        { 'created here' => Card.where.missing(:source).ids,
          'moved' => moves.pluck(:stateable_id),
          'commented on' => Comment.where(source_id: nil).pluck(:card_id),
          # A new place in a board's column changes only this.
          'saved' => Card.where('updated_at > ?', @since).ids }
          .merge(CardEvent.group(:card_id, :action).pluck(:action, :card_id)
                          .group_by { "history: #{it.first}" }.transform_values { it.map(&:last) })
      end

      # A number outlives its card (ADR 0006).
      def deleted
        @deleted ||= CardNumber.where(card_id: nil).order(:project_id, :place).map do |number|
          code = ProjectCode.where(project_id: number.project_id).order(:created_at).last&.code
          "#{code}-#{number.place}"
        end
      end

      # Personal organisations' too: everything goes.
      def others
        tables = { 'organisations' => Organisation.where(codaset: false), 'projects' => Project,
                   'project workflows' => ProjectWorkflow, 'members' => OrganisationMembership,
                   'project admins' => ProjectAdmin }
        counts = tables.to_h do |what, rows|
          ["#{what} added or changed", rows.where('updated_at > ?', @since).count]
        end
        counts.merge('workflow edits' => WorkflowEvent.where.not(actor_id: nil).count)
      end

      def name(card) = [card.number, card.source&.reference].compact.join(' ').presence || card.id
  end
end
