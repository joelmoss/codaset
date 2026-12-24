# frozen_string_literal: true

# Says that one card must be finished before this one. Both are in one organisation, in any project
# and on any workflow, and nothing about either changes but the link.
#
# No card may end up waiting for itself, however long the way round and whether or not the cards on
# it are open: a closed one can be reopened. Two links with no card in common can close such a loop
# between them, so locking the cards is not enough, and every addition in an organisation takes one
# lock first (LockOrder, ADR 0005).
class Card::AddBlocker < Card::Command
  include Card::Linking

  LINK_ACTIONS = %w[add_blocker remove_blocker].freeze

  # Titles in a message go through the session cookie, so a long loop is cut in the middle.
  NAMED = 6

  prop :blocker, ::Card

  def perform
    lock_in_order!(dependencies: @card.organisation_id)
    lock_both
    check_blocker
    CardDependency.create!(blocker: @blocker, blocked: @card)
    record_change('add_blocker', 'add_blocked')
  end

  private

    def other = @blocker

    def check_blocker
      refuse!(:blocks_itself) if @blocker.id == @card.id
      if @blocker.organisation_id != @card.organisation_id
        refuse!(:linked_card_elsewhere, card: short(@blocker))
      end
      if CardDependency.exists?(blocker: @blocker, blocked: @card)
        refuse!(:already_blocks, blocker: short(@blocker))
      end
      way = way_to_blocker
      refuse!(:dependency_loop, cards: named([@blocker.id, *way])) if way
    end

    # The cards from this one to the blocker, each blocking the next, or nil when there is no way
    # through. A step of the search is one query, however many cards it reaches.
    def way_to_blocker
      reached_from = { @card.id => nil }
      frontier = [@card.id]
      while frontier.any? && !reached_from.key?(@blocker.id)
        steps = CardDependency.where(blocker_id: frontier).order(:id).pluck(:blocked_id,
                                                                            :blocker_id)
        steps.reject! { |card_id, _| reached_from.key?(card_id) }
        steps.each { |card_id, from| reached_from[card_id] ||= from }
        frontier = steps.map(&:first).uniq
      end
      return if !reached_from.key?(@blocker.id)

      way = [@blocker.id]
      way.unshift(reached_from[way.first]) while reached_from[way.first]
      way
    end

    # Everybody who can see one card of an organisation can see them all, so each may be named.
    def named(ids)
      titles = ::Card.where(id: ids).pluck(:id, :title).to_h
      # One deleted while the loop was being followed, which opens it.
      refuse!(:family_changed) if titles.size < ids.uniq.size
      names = ids.map { titles[it].squish.truncate(40) }
      names = [*names.first(NAMED / 2), '…', *names.last(NAMED / 2)] if names.size > NAMED + 1
      names.join(' → ')
    end
end
