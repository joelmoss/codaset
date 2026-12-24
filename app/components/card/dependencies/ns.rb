# frozen_string_literal: true

module Components
  # What a card waits for and what waits for it. An open blocker comes before a closed one, which no
  # longer blocks anything but keeps its link.
  class Card::Dependencies < Application
    prop :card, ::Card

    def view_template
      section(id: 'dependencies', class: :@base, aria: { labelledby: 'dependencies-title' }) do
        h2(id: 'dependencies-title', class: :@title) { I18n.t('cards.dependencies.title') }
        blockers = links(@card.blocker_links, :blocker_id)
        blocked = links(@card.blocked_links, :blocked_id)
        if blockers.empty? && blocked.empty?
          p(class: :@empty) { I18n.t('cards.dependencies.empty') }
        end
        render_list('blocked_by', blockers) if blockers.any?
        render_list('blocks', blocked) if blocked.any?
        render_actions
      end
    end

    private

      def links(relation, other) = relation.order(:created_at, :id).map { [it, it[other]] }

      def render_list(as, links)
        h3(id: "#{as}-title", class: :@list_title) { I18n.t(as, scope: 'cards.dependencies') }
        render Components::Card::LinkList.new(
          id: "#{as}-list", labelledby: "#{as}-title", links:, kind: as,
          path: ->(link) { view_context.card_dependency_path(@card, link) }
        )
      end

      def render_actions
        div(class: :@actions) do
          %w[blocked_by blocks].each do |as|
            a(href: view_context.new_card_dependency_path(@card, as:),
              data: { variant_button: true, variant: 'quiet' }) do
              I18n.t("add_#{as}", scope: 'cards.dependencies')
            end
          end
        end
      end
  end
end
