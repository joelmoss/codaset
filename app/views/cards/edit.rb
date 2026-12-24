# frozen_string_literal: true

module Views
  class Cards::Edit < Application
    controller_variable resource: :card

    def view_template
      return render_confirmation if controller.sync_fragment?

      main do
        h1 { 'Edit card' }

        # Revealed by edit.js when the confirmation below finds the card gone. Empty until then,
        # so the alert is announced when its text arrives.
        p(id: 'card-gone', class: :@gone, role: 'alert', hidden: true,
          data: { message: 'This card was deleted or you no longer have access to it. ' \
                           'Changes here can no longer be saved.' })

        # Only here, not on `new`: an unsaved card has no id to lock against and nobody else can
        # be looking at it. The component renders the form bare in that case anyway.
        render Components::Sync::Locks.new(@card) do
          render Components::Card::Resource::Form.new(@card)
        end
        render_delete
      end
    end

    private

      def render_delete
        button(type: 'button', command: 'show-modal', commandfor: 'delete-card', class: :@trigger,
               data: { variant: 'quiet' }) { 'Delete card' }
        dialog(id: 'delete-card', class: :@dialog,
               aria: { labelledby: 'delete-title', describedby: 'delete-detail' }) do
          h2(id: 'delete-title') { 'Delete this card?' }
          render_confirmation
          div(class: :@actions) do
            form(method: 'dialog') { button(type: 'submit', autofocus: true) { 'Cancel' } }
            button(type: 'submit', form: 'confirm-delete', data: { variant: 'danger' }) do
              'Delete permanently'
            end
          end
        end
      end

      # Morph inside the dialog: the editor keeps its draft and an open dialog keeps focus.
      def render_confirmation
        render Components::Sync::Stream.new(
          subscription: { channel: 'Sync::CardChannel', card_id: @card.id },
          url: view_context.edit_card_path(@card),
          heads: controller.sync_heads
        ) do
          div(id: 'delete-detail', aria: { live: 'polite' }) do
            p do
              strong { @card.title_in_database }
              plain ' and its comments and history will be permanently deleted from Codaset.'
              plain " The original stays on #{@card.source.provider_label}." if @card.source
              render_children_left
            end
            render_unblocked
          end
          form(id: 'confirm-delete', method: 'post', action: view_context.card_path(@card)) do
            input(type: 'hidden', name: '_method', value: 'delete')
            input(type: 'hidden', name: 'title_digest', value: ::Card::Destroy.title_digest(@card))
            input(type: 'hidden', name: 'unblocked_digest',
                  value: ::Card::Destroy.digest_ids(unblocked.map(&:id)))
            input(type: 'hidden', name: 'children_digest',
                  value: ::Card::Destroy.digest_ids(child_ids))
            input(type: 'hidden', name: 'authenticity_token',
                  value: view_context.form_authenticity_token)
          end
        end
      end

      # Read once, like the children.
      def unblocked
        @unblocked ||= ::Card::Destroy.unblocks(@card).order(:title).select(:id, :title).to_a
      end

      def render_unblocked
        return if unblocked.empty?

        p { I18n.t('cards.confirmation.unblocked', count: unblocked.size) }
        ul(class: :@unblocked) { unblocked.each { |card| li { card.title } } }
      end

      # Read once, so the number shown and the digest posted are of the same children.
      def child_ids = @child_ids ||= @card.children.ids

      def render_children_left
        return if child_ids.empty?

        plain " #{I18n.t('cards.confirmation.children_left', count: child_ids.size)}"
      end
  end
end
