# frozen_string_literal: true

# The first of a parent's children, in the parent's own order, that somebody could take now: open,
# unassigned, not blocked, and in a status the caller named (WORKFLOW.md). It looks nowhere else and
# changes nothing.
#
#   Card::NextChild.new(parent, actor:, eligible: [{ workflow_id:, status_ids:, start_status_id: }])
#
# `eligible` is one entry for each workflow. A status's name says nothing about whether its cards
# are ready, so the cards of a workflow left out are skipped, and the workflow is reported. With a
# `start_status_id`, the card must also be able to move there once it is the actor's: a status can
# need an assignee, or a role the actor lacks, or be full.
class Card::NextChild
  def initialize(parent, actor:, eligible:)
    @parent = parent
    @actor = actor
    @eligible = eligible.index_by { it.fetch(:workflow_id) }
    @rules = {}
    @occupancy = {}
  end

  def card
    judge
    @card
  end

  # `{ reason => how many }`, of the children before the one chosen, or of them all without one.
  def skipped
    judge
    @skipped
  end

  # Every workflow with a child on it that the caller gave no statuses for.
  def workflows_not_given
    ids = children.map { workflow_id(it) }.uniq - @eligible.keys
    Workflow.where(id: ids).order(:name, :id).to_a
  end

  private

    def judge
      return if @skipped

      @skipped = Hash.new(0)
      @card = children.find do |child|
        reason = reason_to_skip(child)
        @skipped[reason] += 1 if reason
        reason.nil?
      end
    end

    def children
      @children ||= @parent.children.in_child_order.with_current_status
                           .select('statuses.workflow_id AS workflow_id').to_a
                           .tap { Card.count_open_blockers(it) }
    end

    def workflow_id(child) = child[:workflow_id]

    # A card with several reasons is counted once, under the first.
    def reason_to_skip(child)
      return :closed if child.closed?

      entry = @eligible[workflow_id(child)]
      return :workflow_not_given if entry.nil?
      return :status_not_eligible if entry.fetch(:status_ids).exclude?(child.current_state)
      return :assigned if child.assignee_id
      return :blocked if child.open_blocker_count.positive?

      start = entry[:start_status_id]
      :cannot_start if start && !can_start?(child, start)
    end

    # As the move would be judged with the card already the actor's. Only in memory, and put back. A
    # card already there is refused, since there is no such move.
    def can_start?(child, status_id)
      child.assignee = @actor
      workflow = child.workflow
      rules = @rules[workflow.id] ||= Workflow::Rules.new(workflow, actor: @actor)
      status = rules.live_statuses.find { it.id == status_id }
      !status.nil? && rules.check(child, status, occupancy: occupancy(child, status)).ok?
    ensure
      child.restore_attributes(%w[assignee_id])
    end

    # A card limit counts one project's cards.
    def occupancy(child, status)
      @occupancy[[child.project_id, status.id]] ||= Card.counted_with(child).at_status(status).count
    end
end
