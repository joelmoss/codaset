# frozen_string_literal: true

module Components
  class Card::List::Component < Application
    include Phlex::Rails::Helpers::Routes
    include Phlex::Rails::Helpers::TimeAgoInWords

    PHASE_TONES = {
      'triage' => :neutral,
      'plan' => :amber,
      'dev' => :blue,
      'qa' => :violet,
      'closed' => :green
    }.freeze

    prop :cards,       Enumerable, :positional
    prop :empty_label, String, default: 'No cards here yet.'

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
          render_state_badge(card)
          render_meta(card)
          p(class: :@desc) { card.description } if card.description.present?
        end
      end

      def render_state_badge(card)
        state = card.current_state
        tone  = PHASE_TONES.fetch(state.split(':').first, :neutral)
        span(class: :@badge, data: { tone: }) { state }
      end

      def render_meta(card)
        dl(class: :@meta) do
          div(class: :@meta_item) do
            dt(class: :@assignee_icon, aria: { label: 'Assignee' })
            dd(class: :@meta_value) { assignee_label(card) }
          end
          meta_item('Created', "#{time_ago_in_words(card.created_at)} ago " \
                               "by #{card.creator.email_address}")
        end
      end

      def meta_item(label, value)
        div(class: :@meta_item) do
          dt(class: :@meta_label) { label }
          dd(class: :@meta_value) { value }
        end
      end

      def assignee_label(card)
        card.assignee&.email_address || 'Unassigned'
      end
  end
end
