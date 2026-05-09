# frozen_string_literal: true

class HomeController < ApplicationController
  TABS = %w[assigned created].freeze

  def show
    @active_tab = params[:tab].presence_in(TABS) || 'assigned'
    @cards = cards_for(@active_tab).includes(:assignee, :creator, :organisation, :project)
                                   .order(created_at: :desc)
  end

  private

    def cards_for(tab)
      tab == 'assigned' ? Current.user.assigned_cards : Current.user.created_cards
    end
end
