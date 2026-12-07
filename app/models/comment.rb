# frozen_string_literal: true

# What somebody said about a card, in markdown. Written only by its commands — Card::AddComment,
# Card::EditComment and Card::DeleteComment — and only by people who can see the card; only its
# author edits or deletes it.
#
# Not part of the card's history: a comment changes nothing about the card, so it neither moves
# `history_seq` nor writes the card's row, and so takes none of the card locks (ADR 0005). It
# signals the card's own stream, which only the card's page subscribes to: the board shows no
# comments, so a comment costs it no refetch.
#
# `edited_at` is set by an edit, rather than read off `updated_at`, so a comment imported with its
# source's stamps never reads as edited.
class Comment < ApplicationRecord
  include ModelConcerns::Syncable

  belongs_to :card, inverse_of: :comments
  belongs_to :author, class_name: 'User', inverse_of: false

  # Markdown, where a run of spaces is meaning, so it is trimmed as a card's description is.
  normalizes :body, with: ->(text) { text.sub(/\A(?:[[:blank:]]*\R)+/, '').rstrip }

  validates :body, presence: true

  scope :oldest_first, -> { order(created_at: :asc, id: :asc) }

  def edited? = edited_at.present?

  def sync_streams(snapshot) = [Sync::Streams.for_record(snapshot[:card_id])]
end
