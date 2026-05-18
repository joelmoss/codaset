# frozen_string_literal: true

class HomeController < ApplicationController
  TABS = %w[triage assigned created].freeze

  def show
    @active_tab = params[:tab].presence_in(TABS) || 'assigned'
    @cards = cards_for(@active_tab).includes(:assignee, :creator, :organisation, :project)
                                   .order(created_at: :desc)
  end

  private

    def cards_for(tab)
      case tab
      when 'assigned' then Current.user.assigned_cards
      when 'created'  then Current.user.created_cards
      when 'triage'   then triage_cards
      end
    end

    # Cards in triage across every org the current user belongs to. A card is "in triage" when
    # either no transition exists yet (so it sits at the initial state) or its most_recent
    # transition is back to 'triage'. Expressed as the negative of "has a most_recent transition
    # to something other than triage" so a single anti-join covers both shapes.
    def triage_cards
      non_triage = Transition.where(stateable_type: 'Card', most_recent: true)
                             .where.not(to_state: 'triage').select(:stateable_id)
      Card.where(organisation_id: Current.user.organisation_ids).where.not(id: non_triage)
    end
end
