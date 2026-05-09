# frozen_string_literal: true

class CardsController < ApplicationController
  include ControllerConcerns::Crud

  PHASES = %w[plan dev qa].freeze
  LANES  = %w[todo doing done].freeze
  PER_COLUMN_LIMIT = 50

  KanbanColumn = Data.define(:state, :cards, :total)

  def index
    @phase          = params[:phase].presence_in(PHASES) || 'dev'
    @kanban_columns = kanban_columns_for(@phase)
  end

  private

    def resource_for_create = super.tap { it.creator = Current.user }

    def location_after_save
      action_name == 'update' ? @resource : super
    end

    # Builds one KanbanColumn per workflow lane (todo/doing/done) for the given phase.
    # Each column carries up to PER_COLUMN_LIMIT cards plus a total count for the badge.
    # The select aliases transitions.to_state as kanban_state to avoid the N+1 that
    # current_state would trigger via Stateful#current_transition.
    def kanban_columns_for(phase)
      LANES.map do |lane|
        state = "#{phase}:#{lane}"
        scope = collection.joins(:transitions)
                          .where(transitions: { most_recent: true, to_state: state })

        cards = scope.select('cards.*, transitions.to_state AS kanban_state')
                     .order(created_at: :desc)
                     .limit(PER_COLUMN_LIMIT)
                     .to_a

        total = cards.size < PER_COLUMN_LIMIT ? cards.size : scope.count

        KanbanColumn.new(state:, cards:, total:)
      end
    end

    def collection = Card.where(organisation_id: Current.user.organisation_ids)

    def creatable_params = params.expect card: writable_attrs
    def updatable_params = params.expect card: [*writable_attrs, :state]

    def writable_attrs = %i[title description organisation_id project_id assignee_id]
end
