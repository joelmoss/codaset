# frozen_string_literal: true

module Components
  class Card::List < Application
    include Phlex::Rails::Helpers::Routes
    include Phlex::Rails::Helpers::TimeAgoInWords
    include Phlexible::Rails::ControllerVariables
    include ViewConcerns::StateTones

    controller_variable organisation: { allow_undefined: true },
                        project: { allow_undefined: true }

    prop :cards,         Enumerable, :positional
    prop :empty_label,   String, default: 'No cards here yet.'
    prop :show_state,    _Boolean, default: true
    prop :show_assignee, _Boolean, default: true
    prop :show_creator,  _Boolean, default: true

    def view_template
      if @cards.any?
        table(class: :@base) do
          render_head
          tbody { @cards.each { render_row(it) } }
        end
      else
        p(class: :@empty) { @empty_label }
      end
    end

    private

      def render_head
        thead do
          tr do
            th(class: :@th) { 'Title' }
            th(class: %i[@th @th_center]) { 'Type' }
            th(class: :@th) { 'State' } if @show_state
            th(class: :@th) { 'Assignee' } if @show_assignee
            th(class: :@th) { 'Org' } if org_column?
            th(class: :@th) { 'Project' } if project_column?
            th(class: :@th) { 'Created' }
          end
        end
      end

      def render_row(card)
        tr(class: :@row) do
          td(class: :@title_cell) do
            a(href: card_path(card), class: :@title_link) { card.title }
          end
          td(class: %i[@cell @cell_center]) { render_type_icon(card) }
          td(class: :@cell) { render_state_badge(card) } if @show_state
          td(class: :@cell) { assignee_cell(card) } if @show_assignee
          td(class: :@cell) { org_cell(card) } if org_column?
          td(class: :@cell) { project_cell(card) } if project_column?
          td(class: :@cell) { created_label(card) }
        end
      end

      def render_type_icon(card)
        return if card.type.blank?

        span(class: :@type_icon, data: { type: card.type },
             aria: { label: "Type: #{card.type}" }, title: card.type)
      end

      # Reads the aliased columns `with_current_position` selected, so this costs no query per row.
      # Closed is a separate marker rather than a tone, because a card is closed *and* somewhere.
      def render_state_badge(card)
        span(class: :@badge, data: { tone: tone_for(card.current_state) }) { card.position_label }
        span(class: :@closed, title: 'Closed') { 'closed' } if card.closed?
      end

      def assignee_cell(card)
        span(class: :@assignee) do
          span(class: :@assignee_icon, aria: { label: 'Assignee' })
          plain assignee_label(card)
        end
      end

      def org_cell(card)
        return if card.organisation.blank?

        a(href: organisation_path(card.organisation)) { card.organisation.name }
      end

      def project_cell(card)
        return if card.project.blank?

        a(href: organisation_project_path(card.organisation, card.project)) do
          card.project.name
        end
      end

      # When no organisation is selected in the header, surface a per-card Org column so a
      # mixed-org list (e.g. the home dashboard) stays legible. Once an org is selected the
      # header already conveys it, so we drop the column entirely.
      def org_column? = @organisation.blank?

      # Same idea for project: only show the column when no project filter is active. This covers
      # both "no org selected" (multi-org list) and "org selected, no project" (still useful
      # because the user is browsing across that org's projects).
      def project_column? = @project.blank?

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
