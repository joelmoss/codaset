# frozen_string_literal: true

# Shared "card tabs" behaviour for the home dashboard and the organisation/project show pages.
# Each of those pages surfaces the same three tabs — triage, assigned, created — over the same
# card table; the only thing that differs is the slice of cards the page draws from.
# `load_card_tabs` resolves the active tab from params and loads its cards, optionally narrowed to
# a single organisation or project. The home dashboard passes no context and spans every org the
# current user belongs to.
module ControllerConcerns::CardTabs
  extend ActiveSupport::Concern

  TABS = %w[triage assigned created].freeze

  private

    def load_card_tabs(within: nil)
      @active_tab = params[:tab].presence_in(TABS) || 'assigned'
      # `with_current_status` because the list renders a status badge per row, and without it pays
      # a query or two per card.
      @cards = cards_for(@active_tab, within)
               .with_current_status
               .includes(:assignee, :creator, :organisation, :project)
               .order(created_at: :desc)
      @tab_counts = TABS.index_with { cards_for(it, within).count }
    end

    def cards_for(tab, within)
      case tab
      when 'assigned' then narrow(Current.user.assigned_cards, within)
      when 'created'  then narrow(Current.user.created_cards, within)
      when 'triage'   then triage_cards(within)
      end
    end

    # Narrows a user-scoped relation (assigned/created) to a single org or project context. A nil
    # context is the home dashboard, which spans every org the user belongs to, so it adds no
    # further filter and the relation is returned unchanged.
    def narrow(scope, within)
      case within
      when Organisation then scope.where(organisation_id: within.id)
      when Project      then scope.where(project_id: within.id)
      else scope
      end
    end

    # Open cards in a Triage status, whatever workflow they are on — a closed card keeps its
    # status but is on no board, so it needs no triage either. Without a context this spans every
    # org the user belongs to (the home dashboard); an org or project narrows it to that context's
    # cards.
    def triage_cards(within) = triage_base(within).where(closed_at: nil).in_category(:triage)

    def triage_base(within)
      case within
      when Organisation, Project then within.cards
      else Card.visible_to(Current.user)
      end
    end
end
