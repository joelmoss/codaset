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
      # `with_current_position` because the list renders a pipeline+lane badge per row, and without
      # one transitions query per card.
      @cards = cards_for(@active_tab, within)
               .with_current_position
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

    # Cards in triage. A card is "in triage" when either no transition exists yet (so it sits at
    # the initial state) or its most_recent transition is back to 'triage'. Expressed as the
    # negative of "has a most_recent transition to something other than triage" so a single
    # anti-join covers both shapes. Without a context this spans every org the user belongs to (the
    # home dashboard); an org or project narrows it to that context's cards.
    def triage_cards(within)
      non_triage = Transition.where(stateable_type: 'Card', most_recent: true)
                             .where.not(to_state: 'triage').select(:stateable_id)
      triage_base(within).where.not(id: non_triage)
    end

    def triage_base(within)
      case within
      when Organisation, Project then within.cards
      else Card.visible_to(Current.user)
      end
    end
end
