# frozen_string_literal: true

module Components
  class Card::List < Application
    include Phlexible::Rails::ControllerVariables

    controller_variable organisation: { allow_undefined: true },
                        project: { allow_undefined: true }

    prop :cards,         Enumerable, :positional
    prop :empty_label,   String, default: 'No cards here yet.'
    prop :show_state,    _Boolean, default: true
    prop :show_assignee, _Boolean, default: true
    prop :show_creator,  _Boolean, default: true

    def view_template
      if @cards.any?
        # The wrapper is the container the table's narrow layout queries: see ns.module.css.
        div(class: :@container) do
          table(class: :@base) do
            render_head
            tbody { @cards.each { render_row(it) } }
          end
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
            div { render Components::Card::Number.new(card) } if card.number
            a(href: view_context.card_path(card), class: :@title_link) { card.title }
            render Components::Card::ParentLink.new(card)
            whitespace
            render Components::Card::BlockedBadge.new(card)
          end
          td(class: %i[@cell @cell_center]) { render_type_icon(card) }
          # A stacked row has no header above it, so `data-label` names the cell instead. Type and
          # Assignee need none: each starts with an icon that already carries its label.
          td(class: :@cell, data: { label: 'State' }) { render_state_badge(card) } if @show_state
          td(class: :@cell) { assignee_cell(card) } if @show_assignee
          td(class: :@cell, data: { label: 'Org' }) { org_cell(card) } if org_column?
          td(class: :@cell, data: { label: 'Project' }) { project_cell(card) } if project_column?
          td(class: :@cell, data: { label: 'Created' }) { created_label(card) }
        end
      end

      def render_type_icon(card)
        return if card.type.blank?

        span(class: :@type_icon, data: { type: card.type },
             aria: { label: "Type: #{card.type}" }, title: card.type)
      end

      # Reads the aliased columns `with_current_status` selected, so this costs no query per row.
      # Closed is a separate marker rather than a colour, because a card is closed *and* somewhere.
      def render_state_badge(card)
        span(class: :@badge, data: { colour: card.status_colour }) { card.status_label }
        span(class: :@closed, title: 'Closed') { 'closed' } if card.closed?
      end

      def assignee_cell(card)
        span(class: :@assignee) do
          span(class: :@assignee_icon, aria: { label: 'Assignee' })
          plain assignee_label(card)
        end
      end

      def org_cell(card)
        a(href: view_context.organisation_path(card.organisation)) { card.organisation.name }
      end

      def project_cell(card)
        return if card.project.blank?

        a(href: view_context.organisation_project_path(card.organisation, card.project)) do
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
        ago = "#{view_context.time_ago_in_words(card.created_at)} ago"
        @show_creator ? "#{ago} by #{creator_label(card.creator)}" : ago
      end

      def creator_label(user)
        user == Current.user ? 'you' : user.email_address
      end
  end
end
