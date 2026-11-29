# frozen_string_literal: true

# An update offered to a linked copy: what changed in its source since the version it is at, where
# its cards will be once it is accepted, and the accepting (ADR 0004). The `rows` preview and
# `apply!` share one `destination`, so what the person sees is what happens, as with
# Workflow::Switch.
#
# The copy is brought level with its source in place, part by part, matching each by the
# `source_id` it was copied with, never by name: a renamed status is the same status, and its
# cards stay in it. What is per organisation survives: who holds each role, and a colour the copy
# chose itself (`own_colour`). A status the source deleted is archived in the copy after its cards
# move to where the source's own fallback puts them, Workflow#status_matching.
class Workflow::Update
  Row = Data.define(:from, :to, :count)

  def initialize(copy)
    @copy = copy
    @source = copy.source
  end

  # The changes to the source's definition since the copy's version, oldest first, for "what
  # changed". Only an entry that counted a version: what is per organisation there, such as who
  # holds a role, is none of the copy's business.
  def changes = @source.events.where('version > ?', @copy.source_version).reorder(:created_at, :id)

  # One row per status of the copy that holds cards, in board order: the status it is now, and
  # the source's status it will be after the update (the same one, renamed or not, unless the
  # source deleted it).
  def rows
    statuses = @copy.statuses.active.in_board_order.includes(:stage).to_a
    counts = Card.joins(:transitions)
                 .merge(Transition.most_recent.where(to_state: statuses.map(&:id)))
                 .group('transitions.to_state').count
    statuses.filter_map do |status|
      count = counts[status.id]
      Row.new(from: status, to: destination(status), count:) if count
    end
  end

  def count = rows.sum(&:count)

  # Every status of the copy is locked first, in the one order (LockOrder, ADR 0005), so no card
  # moves into one this removes between reading its cards and archiving it.
  def apply!(actor:) = LockOrder.scope { apply_locked!(actor:) }

  private

    def apply_locked!(actor:)
      LockOrder.lock!(statuses: @copy.statuses.to_a)
      stages = sync(@copy.stages, @source.stages, :name, :position, &:destroy_all)
      outcomes = sync(@copy.outcomes.active, @source.outcomes.active, :name, :success,
                      :position) { archive(it) }
      roles = sync(@copy.roles.active, @source.roles.active, :name, :position) { archive(it) }
      statuses = sync_statuses(stages, outcomes)
      remove_statuses(statuses, actor)
      sync_rules(statuses, roles)
      @copy.update!(name: @source.name, movement: @source.movement,
                    source_version: @source.version)
      @copy
    end

    # Outcomes and roles the source removed are archived, as removing them in the editor does, so
    # closed cards and history still name them.
    def archive(parts) = parts.find_each { it.update!(archived_at: Time.current) }

    def live = @live ||= @source.statuses.active.in_board_order.includes(:stage).to_a

    # The source's status a copy status's cards will be in: the same one while the source has it;
    # where the source sent its own cards when it deleted it, following each later deletion; else
    # the source's own fallback for the status's category.
    def destination(status)
      @destinations ||= {}
      @destinations[status.id] ||= begin
        id = status.source_id
        seen = []
        while id && seen.exclude?(id)
          found = live.find { it.id == id }
          break found if found

          seen << id
          id = deleted_to[id]
        end || @source.status_matching(counterpart(status), live:)
      end
    end

    # `{ deleted status id => the status its cards were sent to }`, from the source's history.
    def deleted_to
      @deleted_to ||= @source.events.where(action: 'delete_status')
                             .pluck(Arel.sql("details->>'status_id'"),
                                    Arel.sql("details->>'destination_id'"))
                             .to_h { |from, to| [from, to] }
    end

    # What the source's status was, archived, for its category; the copy's own when it is gone.
    def counterpart(status) = @source.statuses.find_by(id: status.source_id) || status

    # Brings `copies` level with `sources`, by `source_id`. Yields the copies no source matches
    # any more, to be removed. Answers `{ source id => copy }`.
    def sync(copies, sources, *attributes)
      existing = copies.where(source_id: sources.map(&:id)).index_by(&:source_id)
      mapping = sources.to_h do |source|
        part = existing[source.id] || copies.build(source_id: source.id)
        part.update!(**source.slice(*attributes).symbolize_keys)
        [source.id, part]
      end
      yield copies.where.not(id: mapping.values.map(&:id))
      mapping
    end

    def sync_statuses(stages, outcomes)
      existing = @copy.statuses.active.where(source_id: live.map(&:id)).index_by(&:source_id)
      live.to_h do |source|
        status = existing[source.id] || @copy.statuses.build(source_id: source.id)
        status.assign_attributes(
          **source.slice(*Workflows::CopiesParts::STATUS_ATTRIBUTES).symbolize_keys,
          stage: stages[source.stage_id],
          closes_with_outcome: outcomes[source.closes_with_outcome_id]
        )
        status.colour = status.colour_was if status.own_colour? && status.persisted?
        status.save!
        [source.id, status]
      end
    end

    # The cards of every status removed are walked once, in id order (LockOrder, ADR 0005), each
    # sent where the status it is in, read under its lock, goes; then the statuses are archived.
    def remove_statuses(statuses, actor)
      removed = @copy.statuses.active.where.not(id: statuses.values.map(&:id)).to_a
      targets = removed.to_h { [it.id, statuses.fetch(destination(it).id)] }
      LockOrder.each_card(Card.at_any_status(removed), at: removed) do |card|
        card.record_transition!(targets.fetch(card.current_state).id,
                                metadata: { actor_id: actor&.id, source: 'workflow_updated' })
      end
      removed.each do |status|
        status.update!(archived_at: Time.current, final: false, closes_with_outcome: nil)
      end
    end

    # Entry roles and allowed moves, replaced wholesale with the source's.
    def sync_rules(statuses, roles)
      StatusRole.where(status: @copy.statuses).delete_all # rubocop:disable Codaset/BulkCardWrite -- rule rows; AcceptUpdate locks
      StatusRole.joins(:status).merge(@source.statuses.active).find_each do |status_role|
        role = roles[status_role.role_id]
        StatusRole.create!(status: statuses.fetch(status_role.status_id), role:) if role
      end
      @copy.allowed_moves.delete_all # rubocop:disable Codaset/BulkCardWrite -- rule rows, under AcceptUpdate's workflow lock
      @source.allowed_moves.find_each do |move|
        from = statuses[move.from_status_id]
        to = statuses[move.to_status_id]
        @copy.allowed_moves.create!(from_status: from, to_status: to) if from && to
      end
    end
end
