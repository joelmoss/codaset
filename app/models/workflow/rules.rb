# frozen_string_literal: true

# May this person move this card to that status? The one place Codaset answers that (ADR 0003):
# the move command asks it before writing, and the board asks it for every card it renders, so
# the browser can refuse a drag without a request and the server still has the final say.
#
# Built once per workflow and viewer, with everything it needs loaded up front — statuses, allowed
# moves, the roles each status admits and the roles the viewer holds — so a board of two hundred
# cards costs the same few queries as one card. See `refusals`.
#
# The checks run in the prototype's order (`Workflow.check` on `prototype/customisable-workflows`),
# and the first one a move breaks is the reason given:
#
#   1. the status exists and is live; the card is not already in it; the card is not closed
#   2. restricted movement: the move is one the workflow allows
#   3. entry rules: the viewer holds one of the status's roles, if it names any; the card has an
#      assignee, if the status requires one
#   4. card limit: past it warns, or refuses when the limit blocks
#
# The limit needs the destination's occupancy, which only the caller knows how to count (one
# project's open cards). Without it the limit is not checked: the board leaves limits to the
# client, which counts its own columns.
class Workflow::Rules
  Result = ApplicationCommand::Result
  attr_reader :live_statuses

  def initialize(workflow, actor:)
    @workflow = workflow
    @statuses = workflow.statuses.in_board_order.includes(:stage).index_by(&:id)
    @live_statuses = @statuses.values.reject(&:archived?).freeze
    @allowed = workflow.restricted? ? allowed_moves : nil
    @admitting_roles = admitting_roles
    @held_role_ids = held_role_ids(actor)
  end

  # An ApplicationCommand::Result: ok, with any warnings, or refused with the first rule the
  # move breaks. Card::Move adopts it as its own answer.
  def check(card, status, occupancy: nil)
    to = @statuses[status.is_a?(Status) ? status.id : status]
    decision(card, to, card.current_state, occupancy) || ok
  end

  # A card arriving from another workflow (Card::Relocate): no move within this workflow is being
  # made, so restricted movement has nothing to say, but the status's entry rules and card limit
  # still apply — the same as for a move.
  def check_entry(card, status, occupancy: nil)
    to = @statuses[status.is_a?(Status) ? status.id : status]
    return refused(:status_missing) if to.nil? || to.archived?
    return refused(:closed) if card.closed?

    entry_refusal(card, to) || limit_result(to, occupancy) || ok
  end

  # The status's card limit alone, for a card counting toward it again without moving: reopened
  # where it is (Card::Reopen).
  def check_limit(status, occupancy:) = limit_result(@statuses.fetch(status.id), occupancy) || ok

  # Every live status this card may not move to, as `{ status_id => refused Result }`, leaving
  # out its own status (a reorder). The panel supplies counts by status; the board counts locally.
  # Read the source once: a card loaded without `with_current_state` queries on every read.
  def refusals(card, occupancy: nil, from: card.current_state)
    decisions(card, occupancy:, from:).select { |_, result| result.refused? }
  end

  # The panel needs non-blocking warnings too. Omit destinations with nothing to report.
  def decisions(card, occupancy: nil, from: card.current_state)
    live_statuses.each_with_object({}) do |status, results|
      next if status.id == from

      result = decision(card, status, from, occupancy&.fetch(status.id, 0))
      results[status.id] = result if result
    end
  end

  private

    # No result means allowed without warnings. Avoid allocating an OK per card per column.
    def decision(card, to, from, occupancy)
      return refused(:status_missing) if to.nil? || to.archived?
      return refused(:already_there, status: to.name) if to.id == from
      return refused(:closed) if card.closed?

      if @allowed&.exclude?([from, to.id])
        return refused(:not_allowed, from: label_of(from), to: to.label)
      end

      entry_refusal(card, to) || limit_result(to, occupancy)
    end

    def entry_refusal(card, to)
      roles = @admitting_roles.fetch(to.id, {})
      if roles.any? && !roles.keys.intersect?(@held_role_ids)
        return refused(:role_required, roles: or_list(roles.values), status: to.name)
      end

      refused(:assignee_required, status: to.name) if to.requires_assignee && !card.assignee_id
    end

    def limit_result(to, occupancy)
      return if occupancy.nil? || to.card_limit.nil? || occupancy < to.card_limit

      args = { status: to.name, limit: to.card_limit }
      return refused(:limit_reached, **args) if to.card_limit_blocks

      ok(warnings: [[:over_limit, args]])
    end

    def ok(warnings: []) = Result.new(reason: nil, interpolations: {}, warnings:, value: nil)

    def refused(reason, **interpolations)
      Result.new(reason:, interpolations:, warnings: [], value: nil)
    end

    def label_of(status_id) = @statuses[status_id]&.label || I18n.t('commands.removed_status')

    def or_list(names) = names.to_sentence(two_words_connector: ' or ', last_word_connector: ' or ')

    def allowed_moves = @workflow.allowed_moves.pluck(:from_status_id, :to_status_id).to_set

    # `{ status_id => { role_id => name } }`, live roles only: an archived role admits nobody, so
    # a status left naming only archived roles admits anybody again.
    def admitting_roles
      rows = StatusRole.joins(:role).merge(Role.active).where(status_id: @statuses.keys)
                       .pluck(:status_id, :role_id, 'roles.name')
      rows.group_by(&:first).transform_values { |list| list.to_h { |(_, id, name)| [id, name] } }
    end

    # Roles are held in an organisation: the one that owns the workflow, which is where its cards
    # live.
    def held_role_ids(actor)
      return [] if actor.nil?

      RoleHolder.joins(:organisation_membership)
                .where(organisation_memberships: { user_id: actor.id,
                                                   organisation_id: @workflow.organisation_id })
                .pluck(:role_id)
    end
end
