# frozen_string_literal: true

module Components
  # Another card, as a card's page lists it: one link, with whether it is closed, its number, its
  # title, where it is and whose it is. The list preloads `assignee` and adds Card.with_number and
  # Card.with_current_status.
  #
  # With no card it renders nothing but still loads its stylesheet, for a row that a live refresh
  # adds to a page that had none.
  class Card::LinkedCard < Application
    ICONS = {
      open: 'M3 12a9 9 0 1 1 9 9 9 9 0 0 1-9-9',
      closed: 'M3 12a9 9 0 1 1 9 9 9 9 0 0 1-9-9m5 0 3 3 5-6'
    }.freeze

    prop :card, _Nilable(::Card), :positional, default: nil
    # Says how many open cards it waits for. The list counts them first
    # (Card.count_open_blockers).
    prop :blockers, _Boolean, default: false

    def view_template
      return if @card.nil?

      div(class: :@base) do
        a(href: view_context.card_path(@card), class: :@row, data: { closed: @card.closed? }) do
          render_icon
          render_number
          render_subject
          render_state
          span(class: :@person) do
            render Components::Card::Person.new(user: @card.assignee, compact: true)
          end
        end
      end
    end

    private

      def render_icon
        svg(viewBox: '0 0 24 24', width: 16, height: 16, fill: 'none', stroke: 'currentColor',
            stroke_width: 1.8, class: :@icon, aria: { hidden: 'true' }) do |s|
          s.path(d: ICONS.fetch(@card.closed? ? :closed : :open), stroke_linecap: 'round',
                 stroke_linejoin: 'round')
        end
      end

      def render_number
        number = @card.number
        span(class: :@number) { number } if number
      end

      def render_subject
        span(class: :@subject) do
          span(class: :@title) { @card.title }
          if @blockers
            whitespace
            render Components::Card::BlockedBadge.new(@card)
          end
        end
      end

      def render_state
        span(class: :@state) do
          span(class: :@dot, data: { colour: @card.status_colour }, aria: { hidden: 'true' })
          span { @card.status_label }
          span(class: :@closed) { I18n.t('cards.children.closed') } if @card.closed?
        end
      end
  end
end
