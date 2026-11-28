# frozen_string_literal: true

module Workflows
  # Deletes a status by archiving it, after moving its cards, open and closed, to a destination the
  # person picked (ADR 0004). Transitions name statuses by id and the archived row stays, so every
  # card's history keeps the old name.
  #
  # The cards move through `record_transition!`: nobody chose to put them there, so neither the
  # closed guard nor close-on-arrival applies.
  class DeleteStatus < Command
    prop :status_id, String
    prop :destination_id, _Nilable(String)

    def perform
      status = find_status(@status_id)
      refuse!(:last_status) if @workflow.statuses.active.where.not(id: status.id).none?

      cards = Card.at_status(status).to_a
      destination = destination_for(status) if cards.any?
      cards.each do |card|
        card.record_transition!(destination.id, metadata: { actor_id: @actor&.id,
                                                            source: 'status_deleted' })
      end

      # The ids too, so a linked copy's update can send its cards where this person sent theirs.
      record(status: status.label, destination: destination&.label, count: cards.size,
             variant: destination ? 'on' : 'off', status_id: status.id,
             destination_id: destination&.id)
      status.update!(archived_at: Time.current, final: false, closes_with_outcome: nil)
      status
    end

    private

      def destination_for(status)
        refuse!(:destination_needed) if @destination_id.blank?
        refuse!(:destination_invalid) if @destination_id == status.id

        @workflow.statuses.active.find_by(id: @destination_id) || refuse!(:destination_invalid)
      end
  end
end
