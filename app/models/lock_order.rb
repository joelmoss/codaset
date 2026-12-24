# frozen_string_literal: true

# The one lock order every write that moves a card keeps (ADR 0005): workflows → projects →
# statuses → cards, and each of those in id order. Any two writers that take their locks in one
# order can only ever wait for each other, never each hold what the other wants, so none of the
# moves, relocations, undos, status deletions, workflow archives and project changes can deadlock
# against another, and whichever waits re-reads what it is about to change once it is let in.
#
# Before all of them comes the lock on an organisation's dependencies between cards
# (`dependencies:`), an advisory one, since what it guards is a graph and not a row. Only
# Card::AddBlocker takes it.
#
#   LockOrder.lock!(shared: [workflow], projects: [project], statuses: [from, to], cards: [card])
#
# Locks are taken through a ledger that lives for the length of a command (ApplicationCommand#call
# opens one; a command it calls shares it). The ledger is what makes the order checkable: asking
# for a row at a level above one already held — a status once a card is held — or a lower id than
# one already held at the same level raises OutOfOrder. That is a programming error, the shape of
# a deadlock, caught on every run rather than once in production under load. Asking again for a
# row already held is no inversion: it locks again, which Postgres grants at once, and reloads the
# record the caller passed, so it reads the row as it is under the lock.
#
# Modes:
#
# - a workflow is locked FOR NO KEY UPDATE by whatever edits it or moves cards off it in bulk
#   (`workflows:`), and FOR SHARE by a card command, which reads its rules (`shared:`) — so moves
#   do not queue behind each other on the workflow, but an edit to its allowed moves, roles or
#   limits and a move judged on them take turns. A held share is never upgraded: two holders
#   upgrading at once is a deadlock;
# - projects and statuses FOR NO KEY UPDATE, which serialises writers without blocking a row that
#   merely references them (a project_workflows insert takes KEY SHARE) — except a project about to
#   be deleted (`deleted_projects:`), FOR UPDATE from the start. Its DELETE needs FOR UPDATE, and
#   upgrading to it would wait on the KEY SHARE of a card insert that is itself waiting for the
#   project's lock (Card#place!); taken up front, that insert waits instead;
# - cards FOR UPDATE, as `lock!` does.
#
# Card#write_transition! takes its locks through here whenever a ledger is open, which makes this
# the only way a command writes a transition — and the place Slice B of #94 hangs its history
# number. Bulk moves walk their cards with `each_card`.
class LockOrder
  class OutOfOrder < StandardError; end

  KEY = :lock_order
  SHARE = 'FOR SHARE'
  NO_KEY_UPDATE = 'FOR NO KEY UPDATE'
  UPDATE = true # `lock!`'s FOR UPDATE

  class << self
    def current = ActiveSupport::IsolatedExecutionState[KEY]

    # Runs the block with a ledger: the one already open, else a new one for the block's length.
    def scope(&)
      return yield if current

      separately(&)
    end

    # Runs the block with a ledger of its own, whatever is open — another connection's writer, as
    # the tests simulate one landing between a read and a lock.
    def separately
      outer = current
      ActiveSupport::IsolatedExecutionState[KEY] = new
      yield
    ensure
      ActiveSupport::IsolatedExecutionState[KEY] = outer
    end

    def lock!(**) = scope { current.lock!(**) }

    # Walks `cards` in id order, locking each, and yields the ones that, once locked, are still at
    # one of `at` (statuses or their ids) and still one of `cards`. The caller holds `at` already,
    # so nothing can move a card in or out meanwhile; the status check is what makes that a
    # guarantee rather than an assumption.
    #
    # `cards` may say more than where a card is — a project's cards, say — and nothing the caller
    # holds stops that changing: a card relocated to another project using the same workflow is
    # still at one of `at`, but no longer one of the project's cards. So the relation is asked
    # again, in SQL, under the card's lock; the record in hand was read before it.
    def each_card(cards, at:)
      ids = at.map { it.is_a?(Status) ? it.id : it }
      scope do
        cards.find_each do |card|
          current.lock!(cards: [card])
          yield card if ids.include?(card.current_state) && cards.exists?(id: card.id)
        end
      end
    end
  end

  def initialize
    @held = {}
    @level = -1
    @last_id = nil
  end

  def lock!(dependencies: nil, workflows: [], shared: [], projects: [], deleted_projects: [],
            statuses: [], cards: [])
    lock_dependencies(dependencies) if dependencies
    workflow_modes = shared.compact.index_with { SHARE }
                           .merge(workflows.compact.index_with { NO_KEY_UPDATE })
    take(0, workflow_modes.to_a)
    project_modes = projects.compact.index_with { NO_KEY_UPDATE }
                            .merge(deleted_projects.compact.index_with { UPDATE })
    take(1, project_modes.to_a)
    take(2, statuses.compact.map { [it, NO_KEY_UPDATE] })
    take(3, cards.compact.map { [it, UPDATE] })
  end

  # A row this transaction inserted: nobody else can see it until commit, so it is held already.
  def created!(record)
    @held[[record.class.base_class.name, record.id]] = NO_KEY_UPDATE
  end

  private

    # Held until the transaction ends, as a row lock is.
    def lock_dependencies(organisation_id)
      key = ['CardDependency', organisation_id]
      return if @held.key?(key)
      raise OutOfOrder, "#{key.join(' ')} locked after a row" if @level >= 0

      ApplicationRecord.connection.execute(
        ApplicationRecord.sanitize_sql(
          ['SELECT pg_advisory_xact_lock(hashtextextended(?, 0))', key.join(':')]
        )
      )
      @held[key] = UPDATE
    end

    def take(level, entries)
      entries.uniq { it.first.id }.sort_by { it.first.id }.each do |record, mode|
        key = [record.class.base_class.name, record.id]
        held = @held[key]
        if held
          raise OutOfOrder, "#{key.join(' ')} is held FOR SHARE" if held == SHARE && mode != SHARE

          record.lock!(mode)
        else
          check_order!(level, key)
          record.lock!(mode)
          @held[key] = mode
          @level = level
          @last_id = record.id
        end
      end
    end

    def check_order!(level, key)
      return if level > @level
      return if level == @level && key.last > @last_id

      raise OutOfOrder, "#{key.join(' ')} locked after #{@last_id} (level #{@level})"
    end
end
