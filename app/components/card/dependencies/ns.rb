# frozen_string_literal: true

module Components
  # What a card waits for and what waits for it. An open blocker comes before a closed one, which no
  # longer blocks anything but keeps its link.
  #
  # With no links it renders nothing but still loads its stylesheet, for the first link that a live
  # refresh adds.
  class Card::Dependencies < Application
    prop :card, ::Card
    # [link, the other card's id] pairs, oldest first.
    prop :blockers, _Array(_Tuple(ApplicationRecord, String))
    prop :blocked, _Array(_Tuple(ApplicationRecord, String))

    def view_template
      return if @blockers.empty? && @blocked.empty?

      div(id: 'dependencies', class: :@base, tabindex: -1) do
        render_group('blocked_by', @blockers)
        render_group('blocks', @blocked)
      end
    end

    private

      # The id is on the group, not its list, so that a jump to it shows the heading too.
      def render_group(as, links)
        return if links.empty?

        section(id: "#{as}-list", tabindex: -1, data: { card_section: true },
                aria: { labelledby: "#{as}-title" }) do
          h2(id: "#{as}-title", data: { section_heading: true }) do
            I18n.t(as, scope: 'cards.dependencies')
          end
          render Components::Card::LinkList.new(
            labelledby: "#{as}-title", links:, kind: as,
            path: ->(link) { view_context.card_dependency_path(@card, link) }
          )
          a(href: view_context.new_card_dependency_path(@card, as:), class: :@add,
            data: { variant_button: true, variant: 'quiet' }) do
            I18n.t("add_#{as}", scope: 'cards.dependencies')
          end
        end
      end
  end
end
