# frozen_string_literal: true

module Views
  # The children still open under a card about to be closed, and the button that closes it anyway.
  # When there is nothing to confirm any more, it says so, or why the action is refused now.
  class CardConfirmations::Show < Application
    controller_variable :card, :perform, :confirmation, :refusal, :back

    def page_title = I18n.t('cards.confirmation.title')

    def view_template
      main(class: :@page) do
        h1(class: :@title) { I18n.t('cards.confirmation.heading', card: @card.title) }
        @confirmation ? render_confirmation : render_nothing_to_confirm
      end
    end

    private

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
        children = @confirmation.open_children
        p { I18n.t('cards.confirmation.open_children', count: children.size) }
        ul(class: :@list) { children.each { render_child(it) } }
        div(class: :@actions) do
          # The safe choice comes first.
          a(href: @back, data: { variant_button: true, variant: 'quiet' }) do
            I18n.t('cards.confirmation.cancel')
          end
          render_form(I18n.t('cards.confirmation.close'), confirmed: @confirmation.digest)
        end
      end

      def render_child(child)
        li(class: :@item) do
          a(href: view_context.card_path(child)) { child.title }
          span(class: :@detail) do
            [child.status_label, child.project&.name || I18n.t('cards.parent.no_project'),
             child.assignee&.email_address || I18n.t('cards.children.unassigned')].join(', ')
          end
        end
      end

      # Posts what this page was opened with to the action itself.
      def render_form(label, confirmed: nil)
        form(action: view_context.url_for([@perform.to_sym, @card]), method: 'post',
             class: :@form) do
          hidden(_method: 'patch', authenticity_token: view_context.form_authenticity_token,
                 confirmed:)
          fields.each { |name, value| hidden(name => value) }
          button(type: 'submit') { label }
        end
      end

      def fields
        params = view_context.params
        undo = params[:undo]
        flat = params.permit(:outcome_id, :status_id, :project_id, :before_card_id,
                             :after_card_id, :return_to).to_h
        return flat if !undo.respond_to?(:permit)

        flat.merge(undo.permit(*::Card::UndoToken.fields).to_h.transform_keys { "undo[#{it}]" })
      end

      def hidden(**inputs)
        inputs.compact.each { |name, value| input(type: 'hidden', name: name.to_s, value:) }
      end
  end
end
