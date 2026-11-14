# frozen_string_literal: true

module Views
  class Cards::Show < Application
    include Phlex::Rails::Helpers::TimeAgoInWords
    include ViewConcerns::StateTones

    controller_variable resource: :card

    def view_template
      # A refetch asks for the live region alone. Same method builds it either way, so what gets
      # morphed in is by construction what a full page load would have shown.
      return render_synced if controller.sync_fragment?

      main { render_synced }
    end

    private

      # Everything inside is viewer-dependent in at least two ways — `person_label` renders "you",
      # and `render_state_action` embeds a per-session CSRF token — which is exactly why the server
      # broadcasts a signal and each client fetches its own render. Broadcasting HTML would ship
      # one viewer's page, and one viewer's token, to everybody.
      def render_synced
        render Components::Sync::Stream.new(
          subscription: { channel: 'Sync::CardChannel', card_id: @card.id },
          heads: controller.sync_heads
        ) do
          div(class: :@base) do
            render_toolbar
            render_header
            render_finish_prompt
            div(class: :@layout) do
              div(class: :@body) do
                render_description
                render_history
              end
              render_meta_aside
            end
          end
        end
      end

      def render_toolbar
        nav(class: :@toolbar) do
          a(href: root_path, class: :@back_link) { '← Your cards' }
          render_advance_control
          render_pause_control
          render_closure_control
          a(href: edit_card_path(@card), data: { variant_button: true, variant: 'quiet' }) do
            'Edit card'
          end
        end
      end

      # A one-click move along the card's recommended progression ("Resume" for a paused card).
      # Hidden when there is no next step: a closed card, or a project whose pipelines have all
      # been archived and so has nowhere to send a triage card.
      #
      # These affordances own position now — the card form renders no state control at all — so
      # they post BOTH halves of it, which is also what keeps the triage/pipeline pair coherent.
      def render_advance_control
        target = @card.recommended_next_position
        return if target.nil?

        verb = @card.current_state == 'paused' ? 'Resume' : 'Advance'
        render_state_action(target, "#{verb} → #{target}", form_class: :@advance_form)
      end

      # A one-click "Pause" for a card actively in a pipeline's doing lane. Sits beside Advance;
      # hidden everywhere else. Pausing never changes pipeline, so it posts the current one.
      def render_pause_control
        return if !@card.pausable?

        render_state_action(Card::Position.new(pipeline: @card.pipeline, lane: 'paused'), 'Pause',
                            form_class: :@pause_form, variant: 'quiet')
      end

      # Renders a method-override PATCH form that moves the card to a Position. Shared by
      # Advance/Resume and Pause; both reuse CardsController#update. The buttons take the shared
      # element styles (DESIGN.md: variants are attributes), so Advance is the one filled button.
      #
      # Both halves go on the wire because both halves are the position — a Position cannot be half
      # submitted, which is the rule it exists to hold.
      def render_state_action(position, label, form_class:, variant: nil)
        form(action: card_path(@card), method: 'post', class: form_class) do
          input(type: 'hidden', name: '_method', value: 'patch')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'card[pipeline_id]', value: position.pipeline_id)
          input(type: 'hidden', name: 'card[state]', value: position.lane)
          button(type: 'submit', data: { variant: }) { label }
        end
      end

      # Closing is orthogonal to position: the card keeps its pipeline and lane, and reopening
      # restores them. So this sits apart from Advance and Pause, and stays available even on a
      # card that has reached the end of the last pipeline.
      def render_closure_control
        return render_reopen_control if @card.closed?

        form(action: card_path(@card), method: 'post', class: :@close_form) do
          input(type: 'hidden', name: '_method', value: 'patch')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          # Preselects `complete`, the usual reason. The enum's first key is `duplicate`, so a
          # bare Close used to file finished work as a duplicate.
          select(name: 'card[closed_reason]', class: :@close_reason,
                 aria: { label: 'Close reason' }) do
            ::Card.closed_reasons.each_key do |reason|
              option(value: reason, selected: reason == 'complete') { reason.humanize }
            end
          end
          button(type: 'submit', data: { variant: 'quiet' }) { 'Close' }
        end
      end

      # At the end of the workflow Advance has nothing left to offer, and closing as complete is
      # almost always the next step. So the page asks, rather than closing on its own — see
      # Card#finished_workflow? for why that stays a choice.
      def render_finish_prompt
        return if !@card.finished_workflow?

        form(action: card_path(@card), method: 'post', class: :@finish_prompt) do
          input(type: 'hidden', name: '_method', value: 'patch')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'card[closed_reason]', value: 'complete')
          p(class: :@finish_text) do
            strong { 'Done in the last pipeline.' }
            plain ' Close it as complete?'
          end
          button(type: 'submit') { 'Close as complete' }
        end
      end

      def render_reopen_control
        form(action: card_path(@card), method: 'post', class: :@close_form) do
          input(type: 'hidden', name: '_method', value: 'patch')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'card[closed_reason]', value: '')
          button(type: 'submit', data: { variant: 'quiet' }) { 'Reopen' }
        end
      end

      def render_header
        header(class: :@header) do
          div(class: :@heading) do
            h1(class: :@title) { @card.title }
            render_closure_note if @card.closed?
          end
          div(class: :@badge_group) do
            if @card.type.present?
              span(class: :@type_icon, data: { type: @card.type }, role: 'img',
                   aria: { label: "Type: #{@card.type}" }, title: @card.type)
            end
            render_state_badge(@card.current_state, label: @card.position_label)
            span(class: :@closed_badge) { 'closed' } if @card.closed?
          end
        end
      end

      def render_description
        section(class: :@section) do
          h2(class: :@section_title) { 'Description' }
          if @card.description.present?
            p(class: :@description) { @card.description }
          else
            # An empty state names the next step rather than only the absence.
            p(class: %i[@description @description_empty]) do
              plain 'No description yet. '
              a(href: edit_card_path(@card)) { 'Add one' }
            end
          end
        end
      end

      def render_meta_aside
        aside(class: :@meta_card) do
          h2(class: :@section_title) { 'Details' }
          dl(class: :@meta_list) do
            meta_item('Assignee', user_label(@card.assignee), muted: @card.assignee.nil?)
            meta_item('Created by', person_label(@card.creator))
            meta_item('Organisation', @card.organisation.name)
            meta_item('Project', @card.project&.name, muted: @card.project.nil?)
            meta_item('Created', timestamp(@card.created_at))
            meta_item('Updated', timestamp(@card.updated_at))
            meta_item('Moved here', time_in_state_label)
          end
        end
      end

      def render_history
        section(class: :@section) do
          h2(class: :@section_title) { 'Activity' }
          history = transitions_newest_first
          if history.empty?
            p(class: :@history_empty) do
              # The badge goes last: the paragraph is a flex row with a gap, so any punctuation
              # after it would sit a gap's width away.
              plain 'Not moved since it was created in'
              render_state_badge(::Card.initial_state, inline: true)
            end
          else
            ol(class: :@timeline) do
              # Newest first, so the move before each row is the row after it.
              history.each_with_index { |t, i| render_timeline_item(t, history[i + 1]) }
            end
          end
        end
      end

      def render_timeline_item(transition, previous)
        li(class: :@timeline_item) do
          div(class: :@timeline_state) do
            span(class: :@timeline_verb) { timeline_verb(transition, previous) }
            render_state_badge(transition.to_state, label: timeline_label(transition))
          end
          div(class: :@timeline_meta) do
            span(class: :@timeline_actor) { actor_for(transition) }
            span(class: :@timeline_dot) { '·' }
            time(
              class: :@timeline_time,
              datetime: transition.created_at.iso8601,
              title: transition.created_at.to_fs(:long)
            ) { "#{time_ago_in_words(transition.created_at)} ago" }
          end
        end
      end

      # `state` picks the tone, `label` is what is shown — they differ because the tone is keyed on
      # the lane alone while the label carries the pipeline too.
      def render_state_badge(state, label: nil, inline: false)
        classes = inline ? %i[@badge @badge_inline] : :@badge
        span(class: classes, data: { tone: tone_for(state) }) { label || state }
      end

      # Why and by whom, in the page itself: a tooltip on the badge reached neither touch nor
      # keyboard. A card closed with no session (a job, the console) has no closer to name.
      def render_closure_note
        p(class: :@closure_note) do
          plain "Closed as #{@card.closed_reason.humanize(capitalize: false)}"
          plain " by #{person_label(@card.closed_by)}" if @card.closed_by
          plain ', '
          time(datetime: @card.closed_at.iso8601, title: @card.closed_at.to_fs(:long)) do
            timestamp(@card.closed_at)
          end
        end
      end

      # What the move was, so a row reads as a sentence rather than a badge and a name. Pausing
      # and resuming are moves to and from the paused lane, but nobody thinks of them that way.
      def timeline_verb(transition, previous)
        return 'Paused in' if transition.to_state == 'paused'
        return 'Resumed in' if previous&.to_state == 'paused'

        'Moved to'
      end

      # History rows name the pipeline they were in. A pipeline deleted since reads as "(removed)"
      # — the FK nullifies on the one path that destroys a pipeline, Project#destroy.
      def timeline_label(transition)
        return transition.to_state if transition.pipeline_id.nil?

        "#{transition.pipeline&.name || '(removed)'} · #{transition.to_state}"
      end

      def user_label(user) = user&.email_address || 'Unassigned'

      def person_label(user) = user == Current.user ? 'you' : user.email_address

      def timestamp(time)
        return nil if time.nil?

        "#{time_ago_in_words(time)} ago"
      end

      def time_in_state_label
        entered = @card.current_transition&.created_at || @card.created_at
        "#{time_ago_in_words(entered)} ago"
      end

      def transitions_newest_first
        @transitions_newest_first ||= @card.transitions.reverse_order.to_a
      end

      def actors_by_id
        @actors_by_id ||= begin
          ids = transitions_newest_first.filter_map { it.metadata['actor_id'] }.uniq
          ids.empty? ? {} : User.where(id: ids).index_by(&:id)
        end
      end

      def actor_for(transition)
        id = transition.metadata['actor_id']
        actors_by_id[id]&.email_address || 'system'
      end

      def meta_item(label, value, muted: false)
        div(class: :@meta_item) do
          dt(class: :@meta_label) { label }
          dd(class: muted ? %i[@meta_value @meta_value_muted] : :@meta_value) do
            value.presence || '—'
          end
        end
      end
  end
end
