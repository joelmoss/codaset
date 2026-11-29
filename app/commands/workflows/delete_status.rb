# frozen_string_literal: true

module Workflows
  # Deletes a status by archiving it, after moving its cards, open and closed, to a destination the
  # person picked (ADR 0004). Transitions name statuses by id and the archived row stays, so every
  # card's history keeps the old name.
  #
  # The cards move through `record_transition!`: nobody chose to put them there, so neither the
  # closed guard nor close-on-arrival applies.
  #
  # The status and its destination are locked before its cards are read — the one lock order
  # (LockOrder, ADR 0005) — so a card moving into it at the
  # same moment either lands first and is moved out with the rest, or waits, finds the status
  # archived, and is refused. Never archived away with it, off every board.
  class DeleteStatus < Command
    prop :status_id, String
    prop :destination_id, _Nilable(String)

    def perform
      status = find_status(@status_id)
      refuse!(:last_status) if @workflow.statuses.active.where.not(id: status.id).none?

      destination = destination_for(status)
      lock_in_order!(statuses: [status, destination])
      cards = Card.at_status(status)
      refuse!(:destination_needed) if cards.exists? && destination.nil?
      count = 0
      LockOrder.each_card(cards, at: [status]) do |card|
        card.record_transition!(destination.id, metadata: { actor_id: @actor&.id,
                                                            source: 'status_deleted' })
        count += 1
      end

      # The ids too, so a linked copy's update can send its cards where this person sent theirs.
      moved_to = destination if count.positive?
      record(status: status.label, destination: moved_to&.label, count:,
             variant: moved_to ? 'on' : 'off', status_id: status.id, destination_id: moved_to&.id)
      status.update!(archived_at: Time.current, final: false, closes_with_outcome: nil)
      status
    end

    private

      # The destination picked, if any; whether one is needed waits until the cards are read under
      # the lock.
      def destination_for(status)
        return nil if @destination_id.blank?

        refuse!(:destination_invalid) if @destination_id == status.id

        @workflow.statuses.active.find_by(id: @destination_id) || refuse!(:destination_invalid)
      end
  end
end
