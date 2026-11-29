# frozen_string_literal: true

# One entry in a card's history that is not a move: a close, a reopen or a change of project, or
# the undo of one (ADR 0004: "history keeps both the action and its undo"). Moves are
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
# Append-only: a row is never changed or removed once written. Only deleting the card itself
# takes its history with it, which the database's cascade does.
class CardEvent < ApplicationRecord
  ACTIONS = %w[close reopen relocate].freeze

  belongs_to :card
  belongs_to :actor, class_name: 'User', optional: true, inverse_of: false

  scope :oldest_first, -> { order(created_at: :asc, id: :asc) }

  validates :action, inclusion: { in: ACTIONS }

  # Every entry is a step in the card's history, which Undo goes by (Card#advance_history!).
  # Created through `card.events`, so this is the card the command holds, locked.
  after_create { card.advance_history! }

  def readonly? = persisted? || super

  def undo? = details['undo'] == true
  def on_arrival? = details['on_arrival'] == true
end
