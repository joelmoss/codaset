# frozen_string_literal: true

module Views
  # The children still open under a card about to be closed, or the blockers still open on one about
  # to be started, and the button that goes ahead anyway.
  # When there is nothing to confirm any more, it says so, or why the action is refused now.
  class CardConfirmations::Show < Application
    controller_variable :card, :perform, :confirmation, :refusal, :action, :fields, :back

    def page_title = I18n.t('cards.confirmation.title')

    def view_template
      main(class: :@page) do
        h1(class: :@title) do
          I18n.t(heading, scope: 'cards.confirmation', card: @card.title)
        end
        p { @action } if @action
        @confirmation ? render_confirmation : render_nothing_to_confirm
      end
    end

    private

      # Closing is the bigger step when an action both starts and closes a card.
      def heading
        return 'review' if @confirmation.nil?

        @confirmation.open_children.any? ? 'heading' : 'heading_start'
      end

      def render_nothing_to_confirm
        p { @refusal || I18n.t('cards.confirmation.not_needed') }
        div(class: :@actions) do
          render_form(I18n.t('cards.confirmation.continue')) if @refusal.nil?
          a(href: @back, data: { variant_button: true, variant: 'quiet' }) do
            I18n.t('cards.confirmation.back')
          end
        end
      end

      def render_confirmation
        render_open('open_blockers', @confirmation.open_blockers)
        render_open('open_children', @confirmation.open_children)
        div(class: :@actions) do
          # The safe choice comes first.
          a(href: @back, data: { variant_button: true, variant: 'quiet' }) do
            I18n.t('cards.confirmation.cancel')
          end
          label = @confirmation.open_blockers.any? ? 'go_ahead' : 'close'
          render_form(I18n.t(label, scope: 'cards.confirmation'), confirmed: @confirmation.digest)
        end
      end

      def render_open(key, cards)
        return if cards.empty?

        p(id: key) { I18n.t(key, scope: 'cards.confirmation', count: cards.size) }
        ul(class: :@list, aria: { labelledby: key }) do
          cards.each { |card| li(class: :@item) { render Components::Card::LinkedCard.new(card) } }
        end
      end

      # Posts what this page was opened with to the action itself.
      def render_form(label, confirmed: nil)
        form(action: view_context.url_for([@perform.to_sym, @card]), method: 'post',
             class: :@form) do
          hidden(_method: 'patch', authenticity_token: view_context.form_authenticity_token,
                 confirmed:)
          @fields.each { |name, value| hidden(name => value) }
          button(type: 'submit') { label }
        end
      end

      def hidden(**inputs)
        inputs.compact.each { |name, value| input(type: 'hidden', name: name.to_s, value:) }
      end
  end
end
