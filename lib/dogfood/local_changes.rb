# frozen_string_literal: true

module Dogfood
  # What people have done in Codaset since the import, which replacing the dataset would lose. It
  # names cards by reference or number and says what changed, never their text.
  class LocalChanges
    def initialize(dataset)
      @dataset = dataset
      # The import is one transaction, and rows in it can be stamped a moment after this.
      @since = dataset.created_at
    end

    def report(output)
      cards.each { |card, what| output.puts "#{name(card)}: #{what.uniq.sort.join(', ')}" }
      others.each { |what, count| output.puts "#{what}: #{count}" if count.positive? }
      output.puts "#{cards.size} cards changed in Codaset since #{@since.iso8601}"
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
          'edited' => Card.where('activity_at > ?', @since).ids }
          .merge(CardEvent.group(:card_id, :action).pluck(:action, :card_id)
                          .group_by { "history: #{it.first}" }.transform_values { it.map(&:last) })
      end

      def others
        imported = Seeds::Exporters.snapshot_sources.values.pluck('organisation').uniq
        organisations = Organisation.where(codaset: false, personal: false)
        { 'organisations created here' => organisations.where.not(name: imported).count,
          'workflow edits' => WorkflowEvent.where.not(actor_id: nil).count,
          'projects changed' => Project.where(organisation: organisations)
                                       .where('updated_at > ?', @since + 1.minute).count }
      end

      def name(card) = [card.number, card.source&.reference].compact.join(' ').presence || card.id
  end
end
