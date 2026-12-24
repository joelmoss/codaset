# frozen_string_literal: true

# One entry in a card's activity that is not a move: an edit, assignment or comment, a close,
# a reopen or a change of project, or the undo of one (ADR 0004). Moves are
# `transitions`, which say where a card is; these say what else happened to it, and the card
# page's timeline reads both.
#
# Written by the command that did the thing, in its transaction — Card::Close, Card::Reopen,
# Card::Relocate, and Card#transition_to! for a status that closes the cards arriving in it — so the
# act and its history row commit or roll back together. `details` holds what the entry reads with,
# by value: the outcome's name as it was then, the projects a relocation moved between and their
# names, `on_arrival` for a close the move made, and `undo` for one Card::Undo ran. A relocation
# that also changes status writes a transition too; the event is what records the project.
#
# A change of parent, of what blocks what, or of a related card, is recorded on each card it touches
# (Card::Family), with the other card's title by value.
#
# Append-only: a row is never changed or removed once written. Only deleting the card itself
# takes its history with it, which the database's cascade does.
class CardEvent < ApplicationRecord
  HISTORY_ACTIONS = %w[close reopen relocate].freeze
  PARENT_ACTIONS = %w[set_parent remove_parent add_child remove_child].freeze
  # On the blocked card, then on its blocker.
  DEPENDENCY_ACTIONS = %w[add_blocker remove_blocker add_blocked remove_blocked].freeze
  # On both cards alike.
  RELATION_ACTIONS = %w[add_related remove_related].freeze
  ACTIONS = (HISTORY_ACTIONS + PARENT_ACTIONS + DEPENDENCY_ACTIONS + RELATION_ACTIONS +
             %w[edit assign add_comment edit_comment delete_comment]).freeze

  belongs_to :card
  belongs_to :actor, class_name: 'User', optional: true, inverse_of: false

  scope :oldest_first, -> { order(created_at: :asc, id: :asc) }

  validates :action, inclusion: { in: ACTIONS }

  before_create { details['client'] = Current.api_client if Current.api_client }

  # Edits and assignments do not invalidate Undo (ADR 0005).
  after_create { card.advance_history! if HISTORY_ACTIONS.include?(action) }

  def client = details['client']

  def readonly? = persisted? || super

  def undo? = details['undo'] == true
  def on_arrival? = details['on_arrival'] == true
end
