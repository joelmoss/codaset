# frozen_string_literal: true

module Components
  # The card page's workflow actions (ADR 0004): where the card is, then the one action most likely
  # to come next, Resume or Advance, or Reopen for a closed card. The status is a disclosure holding
  # everything else: Pause to each Waiting status, Move to any status, Close as one of the
  # workflow's outcomes, and a link to move it to another project or workflow.
  #
  # Everything it offers comes from Card::Actions, which asked Workflow::Rules for this viewer, so
  # a move the viewer may not make is shown disabled with the rules' own reason beside it (ADR
  # 0003), as visible text rather than a tooltip, and tied to its button with
  # `aria-describedby`. The server judges the move again when it arrives.
  #
  # Each control is a plain form posting to one of the card's command endpoints, so the panel
  # works before, and without, any script. It sits inside the card page's <sync-stream>, so a
  # change anywhere that alters what the viewer may do (a move, an assignee, a workflow edit)
  # refetches it. The disclosure stays as the viewer left it.
  class Card::Panel < Application
    prop :card, ::Card
    prop :actions, ::Card::Actions

    def view_template
      section(class: :@base, aria: { labelledby: 'card-panel-title' }) do
        h2(class: :@visually_hidden, id: 'card-panel-title') { t('title') }
        header do
          details(id: 'card-panel-actions', class: :@disclosure) do
            render_status
            div(class: :@secondary) do
              @card.closed? ? render_closed_note : render_secondary
              render_relocate
            end
          end
        end
        @card.closed? ? render_reopen : render_primary
      end
    end

    private

      # The label is read out with what opening it is for, since the chevron only shows that.
      def render_status
        summary(class: :@status) do
          span(class: :@state, data: { colour: @card.status_colour }) do
            span(class: :@dot, aria: { hidden: 'true' })
            span(class: :@state_label) { @card.status_label }
          end
          span(class: :@closed_label) { 'Closed' } if @card.closed?
          whitespace
          span(class: :@visually_hidden) { t('move_to') }
        end
      end

      def render_primary
        primary = @actions.primary
        return if primary.nil?

        div(class: :@primary) do
          render_action(primary, primary_label(primary), variant: nil)
          render_reason(primary) if !primary.allowed?
        end
      end

      def render_secondary
        render_pauses
        render_moves
        render_close
      end

      # A Pause per Waiting status, then the reason for each refused one.
      def render_pauses
        pauses = @actions.pauses
        return if pauses.empty?

        div(class: :@group) do
          div(class: :@buttons) do
            pauses.each do |pause|
              render_action(pause, t('pause', status: pause.status.label), variant: 'quiet')
            end
          end
          pauses.reject(&:allowed?).each { render_reason(it) }
        end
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

      def reason_id(action)
        ['card-panel', action.verb, action.status&.id, 'reason'].compact.join('-')
      end

      # Every live status, in board order. One form, a submit button per status naming it, so a
      # choice is one click and needs no script. The current status and refused ones are disabled;
      # a refused one says why underneath.
      def render_moves
        return if @actions.moves.empty?

        div(class: :@group) do
          p(class: :@label, id: 'card-panel-move-label') { t('move_to') }
          command_form(view_context.move_card_path(@card)) do
            ul(class: :@move_list, role: 'list', aria: { labelledby: 'card-panel-move-label' }) do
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

        div(class: :@group, role: 'group', aria: { labelledby: 'card-panel-close-label' }) do
          p(class: :@label, id: 'card-panel-close-label') { t('close_as') }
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

      def render_closed_note
        p(class: :@closed_note) { t('closed', status: @card.status_label) }
      end

      # Refused when the card's status is at a limit that blocks, as the command would refuse it.
      def render_reopen
        action = @actions.closure
        div(class: :@primary) do
          command_form(view_context.reopen_card_path(@card)) do
            button(type: 'submit', data: { verb: action.verb }, disabled: !action.allowed?,
                   aria: { describedby: (reason_id(action) if !action.allowed?) }) { t('reopen') }
          end
          render_reason(action) if !action.allowed?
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
