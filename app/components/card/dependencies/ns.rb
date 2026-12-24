# frozen_string_literal: true

module Components
  # What a card waits for and what waits for it. An open blocker comes before a closed one, which no
  # longer blocks anything but keeps its link.
  class Card::Dependencies < Application
    prop :card, ::Card

    def view_template
      section(id: 'dependencies', class: :@base, aria: { labelledby: 'dependencies-title' }) do
        h2(id: 'dependencies-title', class: :@title) { I18n.t('cards.dependencies.title') }
        if blockers.empty? && blocked.empty?
          p(class: :@empty) { I18n.t('cards.dependencies.empty') }
        end
        render_list('blocked_by', blockers) if blockers.any?
        render_list('blocks', blocked) if blocked.any?
        render_actions
      end
    end

    private

      def blockers = @blockers ||= links(@card.blocker_links, :blocker)
      def blocked = @blocked ||= links(@card.blocked_links, :blocked)

      # [link, the card at its other end], the open ones first and each half oldest first.
      def links(relation, other)
        rows = relation.order(:created_at, :id).to_a
        cards = ::Card.where(id: rows.pluck("#{other}_id")).with_current_status
                      .preload(:project, :assignee).index_by(&:id)
        rows.map { [it, cards[it["#{other}_id"]]] }
            .select { |_, card| card } # One may be deleted between the two reads.
            .partition { |_, card| !card.closed? }.flatten(1)
      end

      def render_list(as, links)
        h3(id: "#{as}-title", class: :@list_title) { I18n.t(as, scope: 'cards.dependencies') }
        ul(class: :@list, aria: { labelledby: "#{as}-title" }) do
          links.each { |link, other| render_link(link, other) }
        end
      end

      def render_link(link, other)
        li(id: "dependency-#{link.id}", class: :@item, data: { closed: other.closed? }) do
          render Components::Card::LinkedCard.new(other)
          form(action: view_context.card_dependency_path(@card, link), method: 'post',
               class: :@remove) do
            input(type: 'hidden', name: '_method', value: 'delete')
            input(type: 'hidden', name: 'authenticity_token',
                  value: view_context.form_authenticity_token)
            button(type: 'submit', data: { variant: 'quiet' },
                   aria: { label: I18n.t('cards.dependencies.remove_label', card: other.title) }) do
              I18n.t('cards.dependencies.remove')
            end
          end
        end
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
