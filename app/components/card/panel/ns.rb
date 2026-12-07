# frozen_string_literal: true

module Components
  # The card page's workflow actions (ADR 0004): Resume or Advance, Pause to each Waiting status,
  # Move to any status, and Close as one of the workflow's outcomes — or, for a closed card, what
  # it was closed as and Reopen. Last, a link to move it to another project or workflow.
  #
  # Everything it offers comes from Card::Actions, which asked Workflow::Rules for this viewer, so
  # a move the viewer may not make is shown disabled with the rules' own reason beside it (ADR
  # 0003), as visible text rather than a tooltip, and tied to its button with
  # `aria-describedby`. The server judges the move again when it arrives.
  #
  # Each control is a plain form posting to one of the card's command endpoints, so the panel
  # works before, and without, any script. It sits inside the card page's <sync-stream>, so a
  # change anywhere that alters what the viewer may do — a move, an assignee, a workflow edit —
  # refetches it.
  class Card::Panel < Application
    prop :card, ::Card
    prop :actions, ::Card::Actions

    def view_template
      section(class: :@base, aria: { labelledby: 'card-panel-title' }) do
        h2(class: :@title, id: 'card-panel-title') { t('title') }
        @card.closed? ? render_closed : render_open
        render_relocate
      end
    end

    private

      def render_open
        render_moves
        render_close
      end

      # Advance or Resume, then a Pause per Waiting status, each refused one followed by its
      # reason, so the reason sits under the button it explains.
      def render_moves
        primary = @actions.primary
        pauses = @actions.pauses
        return render_move_to if primary.nil? && pauses.empty?

        div(class: :@moves) do
          if primary
            div(class: :@buttons) { render_action(primary, primary_label(primary), variant: nil) }
            render_reason(primary) if !primary.allowed?
          end

          if pauses.any?
            div(class: :@buttons) do
              pauses.each do |pause|
                render_action(pause, t('pause', status: pause.status.label), variant: 'quiet')
              end
            end
            pauses.reject(&:allowed?).each { render_reason(it) }
          end
        end

        render_move_to
      end

      def primary_label(action)
        t(action.verb, status: action.status.label)
      end

      # One button, one form. Disabled, and described by its reason, when the rules refuse it.
      def render_action(action, label, variant:)
        command_form(view_context.move_card_path(@card)) do
          input(type: 'hidden', name: 'status_id', value: action.status.id)
          button(type: 'submit', data: { variant:, verb: action.verb }, disabled: !action.allowed?,
                 aria: { describedby: (reason_id(action) if !action.allowed?) }) do
            span(class: :@dot, data: { colour: action.status.colour }) if action.verb == :pause
            plain label
          end
        end
      end

      def render_reason(action)
        p(class: :@reason, id: reason_id(action)) do
          span(class: :@lock, aria: { hidden: 'true' })
          span { action.reason }
        end
      end

      def reason_id(action) = "card-panel-#{action.verb}-#{action.status.id}-reason"

      # Every live status, in board order. One form, a submit button per status naming it, so a
      # choice is one click and needs no script. The current status and refused ones are disabled;
      # a refused one says why underneath. A disclosure keeps the list out of the way until wanted.
      def render_move_to
        details(class: :@move_to) do
          summary(class: :@move_to_summary) { t('move_to') }
          command_form(view_context.move_card_path(@card)) do
            ul(class: :@move_list, role: 'list') do
              @actions.moves.each { render_move_option(it) }
            end
          end
        end
      end

      def render_move_option(action)
        li(class: :@move_item) do
          id = "card-panel-move-#{action.status.id}-reason"
          button(type: 'submit', name: 'status_id', value: action.status.id,
                 class: :@move_option, disabled: action.current? || !action.allowed?,
                 aria: { describedby: (id if !action.allowed?),
                         current: (action.current? ? 'true' : nil) }) do
            span(class: :@dot, data: { colour: action.status.colour })
            span(class: :@move_label) { action.status.label }
            span(class: :@move_here) { t('here') } if action.current?
          end
          if !action.allowed?
            p(class: %i[@reason @move_reason], id:) do
              span(class: :@lock, aria: { hidden: 'true' })
              span { action.reason }
            end
          end
        end
      end

      # Closing is orthogonal to position, so it sits apart from the moves: one button per
      # outcome, the successful ones marked.
      def render_close
        outcomes = @card.workflow.outcomes.active.in_order.to_a
        return if outcomes.empty?

        div(class: :@group) do
          h3(class: :@label) { t('close_as') }
          command_form(view_context.close_card_path(@card)) do
            div(class: :@buttons) do
              outcomes.each do |outcome|
                button(type: 'submit', name: 'outcome_id', value: outcome.id, class: :@outcome,
                       data: { variant: 'quiet', success: outcome.success.to_s }) { outcome.name }
              end
            end
          end
        end
      end

      def render_closed
        div(class: :@closed) do
          p(class: :@closed_text) do
            plain t('closed', status: @card.status_label)
          end
          command_form(view_context.reopen_card_path(@card)) do
            button(type: 'submit', data: { variant: 'quiet' }) { t('reopen') }
          end
        end
      end

      # Another project or workflow is a page of its own, which shows where the card lands before
      # it moves (CardsController#relocation). Offered closed too: a closed card may still change
      # project while it keeps its status.
      def render_relocate
        a(href: view_context.relocation_card_path(@card), class: :@relocate) { t('relocate') }
      end

      # A method-override PATCH form posting to one of the card's command endpoints.
      def command_form(action, &)
        form(action:, method: 'post', class: :@form) do
          input(type: 'hidden', name: '_method', value: 'patch')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          yield
        end
      end

      def t(key, **) = I18n.t(key, scope: 'cards.panel', **)
  end
end
