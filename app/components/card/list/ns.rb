# frozen_string_literal: true

module Components
  class Card::List < Application
    include Phlex::Rails::Helpers::Routes
    include Phlex::Rails::Helpers::TimeAgoInWords
    include Phlexible::Rails::ControllerVariables

    controller_variable organisation: { allow_undefined: true },
                        project: { allow_undefined: true }

    PHASE_TONES = {
      'triage' => :neutral,
      'plan' => :amber,
      'dev' => :blue,
      'qa' => :violet,
      'closed' => :green
    }.freeze

    prop :cards,         Enumerable, :positional
    prop :empty_label,   String, default: 'No cards here yet.'
    prop :show_assignee, _Boolean, default: true
    prop :show_creator,  _Boolean, default: true

    def view_template
      if @cards.any?
        ul(class: :@base) { @cards.each { |card| render_row(card) } }
      else
        p(class: :@empty) { @empty_label }
      end
    end

    private

      def render_row(card)
        li(class: :@row) do
          a(href: card_path(card), class: :@title_link) { card.title }
          render_badge_group(card)
          render_meta(card)
        end
      end

      def render_badge_group(card)
        div(class: :@badge_group) do
          if card.type.present?
            span(class: :@type_icon, data: { type: card.type },
                 aria: { label: "Type: #{card.type}" }, title: card.type)
          end
          render_state_badge(card)
        end
      end

      def render_state_badge(card)
        state = card.current_state
        tone  = PHASE_TONES.fetch(state.split(':').first, :neutral)
        span(class: :@badge, data: { tone: }) { state }
      end

      def render_meta(card)
        dl(class: :@meta) do
          if @show_assignee
            div(class: :@meta_item) do
              dt(class: :@assignee_icon, aria: { label: 'Assignee' })
              dd(class: :@meta_value) { assignee_label(card) }
            end
          end
          if show_org?(card)
            meta_item('Org') do
              a(href: organisation_path(card.organisation)) { card.organisation.name }
            end
          end
          if show_project?(card)
            meta_item('Project') do
              a(href: organisation_project_path(card.organisation, card.project)) do
                card.project.name
              end
            end
          end
          meta_item('Created', created_label(card))
        end
      end

      # When no organisation is selected in the header, surface each card's org so a mixed-org
      # list (e.g. the home dashboard) is still legible. Once an org is selected the header
      # already conveys it, so we suppress the per-row label.
      def show_org?(card)
        @organisation.blank? && card.organisation.present?
      end

      # Same idea for project: only surface it on the row when no project filter is active.
      # This covers both "no org selected" (multi-org list) and "org selected, no project"
      # (still useful because the user is browsing across that org's projects).
      def show_project?(card)
        @project.blank? && card.project.present?
      end

      def meta_item(label, value = nil, &block)
        div(class: :@meta_item) do
          dt(class: :@meta_label) { label }
          dd(class: :@meta_value) { block ? yield : value }
        end
      end

      def assignee_label(card)
        card.assignee&.email_address || 'Unassigned'
      end

      def created_label(card)
        ago = "#{time_ago_in_words(card.created_at)} ago"
        @show_creator ? "#{ago} by #{creator_label(card.creator)}" : ago
      end

      def creator_label(user)
        user == Current.user ? 'you' : user.email_address
      end
  end
end
