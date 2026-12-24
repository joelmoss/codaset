# frozen_string_literal: true

module Seeds
  # The parents, child order and dependencies that GitHub's issues have, read from the exports and
  # given to the cards made from them. Shortcut's stories are a snapshot, and come without theirs.
  #
  # Every rule the commands hold (Card::SetParent, Card::AddBlocker) is checked first, because the
  # rows are written directly: an import has no actor, and its links are no step in a card's
  # history.
  class Source::Links
    # Its message names issues, which are public references, and nothing else.
    class Invalid < StandardError; end

    # All by URL. `children` is `{ parent => [child, …] }` in GitHub's order, and `blocks` holds
    # [blocker, blocked] pairs.
    attr_reader :children, :blocks

    def initialize(exports)
      @tickets = exports.values.select { it.dig('source', 'provider') == 'github' }
                        .flat_map { it.fetch('tickets') }.index_by { it.fetch('url') }
      @children = @tickets.transform_values { it.fetch('children') }.compact_blank
      @blocks = pairs('blocked_by').to_set(&:reverse)
    end

    def load!(dataset)
      check!
      cards = Card.joins(:source).where(card_sources: { dataset_id: dataset.id, url: linked })
                  .select('cards.*, card_sources.url AS source_url').index_by { it[:source_url] }
      @children.each do |parent, urls|
        urls.each.with_index(1) do |url, position|
          child = cards.fetch(url)
          child.parent = cards.fetch(parent)
          child.child_position = position
          # Neither its own edit nor a change to any rule of its own.
          child.save!(validate: false, touch: false)
        end
      end
      @blocks.each do |blocker, blocked|
        CardDependency.create!(blocker: cards.fetch(blocker), blocked: cards.fetch(blocked))
      end
    end

    # Raises unless the database holds exactly these links: the same children in the same order, and
    # the same card at each end of every dependency.
    def verify!
      stored = Card.where.not(parent_id: nil).joins(:source)
                   .joins('JOIN card_sources parents ON parents.card_id = cards.parent_id')
                   .in_child_order.pluck('parents.url', 'card_sources.url')
      dependencies = CardDependency
                     .joins('JOIN card_sources blockers ON blockers.card_id = blocker_id')
                     .joins('JOIN card_sources blocked ON blocked.card_id = blocked_id')
                     .pluck('blockers.url', 'blocked.url')
      found = stored.group_by(&:first).transform_values { it.map(&:last) }
      wrong = (@children.keys | found.keys).reject { @children[it] == found[it] }
      invalid!('Children or their order differ', wrong) if wrong.any?
      wrong = (@blocks ^ dependencies).flat_map(&:itself)
      invalid!('Dependencies differ', wrong) if wrong.any?
      return if stored.size == Card.where.not(parent_id: nil).count &&
                dependencies.size == CardDependency.count

      raise Invalid, 'There are links between cards that no issue has'
    end

    # `{ repository => [parents, children, dependencies] }`, a dependency counted for the issue it
    # blocks.
    def counts
      by_repository = @tickets.keys.group_by { repository(it) }
      by_repository.transform_values do |urls|
        [urls.count { @children.key?(it) }, urls.sum { @children.fetch(it, []).size },
         @blocks.count { |_, blocked| urls.include?(blocked) }]
      end
    end

    private

      # An issue with each of the ones it names in a field.
      def pairs(field)
        @tickets.flat_map { |url, ticket| ticket.fetch(field).map { [url, it] } }
      end

      def linked = [*@children.keys, *@children.values.flatten, *@blocks.to_a.flatten].uniq

      def check!
        missing = linked - @tickets.keys
        invalid!('A linked issue is not in the import', missing) if missing.any?
        check_parents!
        check_blocks!
      end

      # An issue names its parent and the parent names its children. If the two disagree, one was
      # read before a change and the other after it.
      def check_parents!
        claimed = @tickets.filter_map { |url, ticket| [ticket['parent'], url] if ticket['parent'] }
        listed = @children.flat_map { |parent, urls| urls.map { [parent, it] } }
        wrong = (claimed.to_set ^ listed).flat_map(&:itself)
        invalid!('An issue and its parent disagree, so fetch again', wrong) if wrong.any?
        repeated = listed.map(&:last).tally.select { |_, times| times > 1 }.keys
        invalid!('An issue has two parents', repeated) if repeated.any?
        middle = @children.keys & listed.map(&:last)
        invalid!('A child has children of its own', middle) if middle.any?
      end

      def check_blocks!
        wrong = (@blocks ^ pairs('blocking')).flat_map(&:itself)
        invalid!('An issue and its blocker disagree, so fetch again', wrong) if wrong.any?
        loop = in_a_loop
        invalid!('Issues block each other in a loop', loop) if loop.any?
      end

      # Taking away every issue nothing blocks, again and again, leaves only the ones in a loop, or
      # behind one.
      def in_a_loop
        waiting = @blocks.group_by(&:last).transform_values { it.map(&:first) }
        loop do
          free = waiting.select { |_, blockers| blockers.none? { waiting.key?(it) } }.keys
          return waiting.keys if free.empty?

          free.each { waiting.delete(it) }
        end
      end

      def invalid!(problem, urls)
        names = urls.uniq.sort.map { "#{repository(it)}##{it[/\d+\z/]}" }
        more = " and #{names.size - 10} more" if names.size > 10
        raise Invalid, "#{problem}: #{names.first(10).join(', ')}#{more}"
      end

      def repository(url) = url[%r{github\.com/([^/]+/[^/]+)}, 1]
  end
end
