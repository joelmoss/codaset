# frozen_string_literal: true

module Views
  class Cards::Show < Application
    controller_variable resource: :card
    register_element :card_detail

    ICONS = {
      back: 'M20 12H4m7-7-7 7 7 7',
      copy: 'M8 8h12v13H8zM4 16V3h12',
      down: 'm6 9 6 6 6-6',
      activity: 'M3 12a9 9 0 1 1 9 9 9 9 0 0 1-9-9m9-5v5l3 2',
      comments: 'M4 4h16v13H9l-5 4z',
      blocked: 'M3 12a9 9 0 1 1 9 9 9 9 0 0 1-9-9m5 0h8',
      description: 'M4 5h16M4 10h16M4 15h16M4 20h10',
      children: 'M5 4v13q0 2 2 2h4M5 8h6M12 5h8v6h-8zM12 16h8v6h-8z',
      related: 'M9 15l6-6M8 11l-3 3a4 4 0 0 0 6 6l3-3M10 7l3-3a4 4 0 0 1 6 6l-3 3'
    }.freeze

    def view_template
      # A refetch asks for the live region alone. Same method builds it either way, so what gets
      # morphed in is by construction what a full page load would have shown.
      return render_synced if controller.sync_fragment?

      main do
        render_synced
        render_undo
      end
    end

    private

      # Everything inside is viewer-dependent in at least three ways — `person_label` renders
      # "you", the panel's moves are the rules' answer for this viewer, and its forms embed a
      # per-session CSRF token — which is exactly why the server
      # broadcasts a signal and each client fetches its own render. Broadcasting HTML would ship
      # one viewer's page, and one viewer's token, to everybody.
      def render_synced
        render Components::Sync::Stream.new(
          subscription: { channel: 'Sync::CardChannel', card_id: @card.id },
          heads: controller.sync_heads
        ) do
          card_detail(class: :@base, id: 'card-detail') do
            render_toolbar
            div(class: :@layout) do
              render_header
              render_meta_aside
              div(class: :@body) do
                render_description
                render_relationships
                render Components::Card::Comments.new(card: @card, comments:, viewer: Current.user)
                render_history
              end
            end
          end
        end
      end

      def render_relationships
        # Register the assets even for a card with no links yet: its first link can arrive live.
        render Components::Card::LinkedCard.new
        render Components::Card::LinkList.new
        render Components::Card::Children.new(card: @card, children:)
        render Components::Card::Dependencies.new(card: @card, blockers:, blocked:)
        render Components::Card::Related.new(card: @card, links: related)
      end

      def children
        @children ||= begin
          cards = @card.children.in_child_order.with_current_status.with_number
                       .preload(:assignee).to_a
          ::Card.count_open_blockers(cards) if cards.any?
          cards
        end
      end

      def blockers
        @blockers ||= @card.blocker_links.order(:created_at, :id).map { [it, it.blocker_id] }
      end

      def blocked
        @blocked ||= @card.blocked_links.order(:created_at, :id).map { [it, it.blocked_id] }
      end

      def related
        @related ||= CardRelation.of(@card.id).order(:created_at, :id).map do |link|
          [link, link.other_id(@card)]
        end
      end

      def render_toolbar
        nav(class: :@toolbar, aria: { label: 'Card navigation' }) do
          a(href: view_context.root_path, class: :@back_link) do
            icon(:back)
            plain 'Your cards'
          end
          span(aria: { hidden: 'true' }) { '/' }
          copy_button(@card.number || 'Copy link', view_context.card_url(@card), 'Copy card link')
          div(class: :@tools) do
            render_link_menu
            a(href: view_context.edit_card_path(@card),
              data: { variant_button: true, variant: 'quiet' }) { 'Edit card' }
          end
        end
      end

      def render_link_menu
        details(id: 'link-cards', class: :@link_menu) do
          summary do
            plain 'Link cards'
            icon(:down)
          end
          div do
            if @card.parent
              p { I18n.t('cards.children.is_a_child') }
            else
              a(href: view_context.new_card_child_path(@card)) { I18n.t('cards.children.create') }
              a(href: view_context.search_card_children_path(@card)) do
                I18n.t('cards.children.add')
              end
            end
            %w[blocked_by blocks].each do |as|
              a(href: view_context.new_card_dependency_path(@card, as:)) do
                I18n.t("cards.dependencies.add_#{as}")
              end
            end
            a(href: view_context.new_card_relation_path(@card)) { I18n.t('cards.related.add') }
          end
        end
      end

      def copy_button(text, value, label)
        span(class: :@copy) do
          button(type: 'button', data: { copy: value }, aria: { label: "#{label}: #{text}" }) do
            span { text }
            icon(:copy)
          end
          span(role: 'status')
        end
      end

      def icon(key)
        svg(viewBox: '0 0 24 24', width: 16, height: 16, fill: 'none', stroke: 'currentColor',
            stroke_width: 1.8, aria: { hidden: 'true' }) do |s|
          s.path(d: ICONS.fetch(key), stroke_linecap: 'round', stroke_linejoin: 'round')
        end
      end

      # In a final status and still open, closing is almost always the next step. So the page
      # asks, rather than closing on its own — see Card#finished_workflow? for why that stays a
      # choice. Offers the workflow's first successful outcome.
      def render_finish_prompt
        return if !@card.finished_workflow?

        outcome = @card.workflow.outcomes.active.in_order.find_by(success: true)
        return if outcome.nil?

        form(action: view_context.close_card_path(@card), method: 'post', class: :@finish_prompt) do
          input(type: 'hidden', name: '_method', value: 'patch')
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'outcome_id', value: outcome.id)
          p(class: :@finish_text) do
            strong { I18n.t('cards.panel.finished') }
            plain " #{I18n.t('cards.panel.finished_detail', status: @card.status.name)}"
          end
          button(type: 'submit') { I18n.t('cards.panel.finish', outcome: outcome.name) }
        end
      end

      # What just happened, with an Undo — only on the page the command redirected to.
      # Outside the <sync-stream>: see Components::Card::UndoBar.
      def render_undo
        undo = view_context.flash[:undo]
        return if !undo.is_a?(Hash)

        undo = undo.to_h.stringify_keys
        # The change may have been to a child, added from this page.
        other = undo['card_id'] && ::Card.visible_to(Current.user).find_by(id: undo['card_id'])
        return if undo['card_id'] && other.nil?

        render Components::Card::UndoBar.new(card: other || @card, message: undo['message'],
                                             token: ::Card::UndoToken.from_params(undo),
                                             shown_on: (@card if other))
      end

      def render_header
        header(class: :@header) do
          render_parent_link if @card.parent
          h1(class: :@title) { @card.title }
          render_closure_note if @card.closed?
          render Components::Card::BlockedBadge.new(@card, href: '#dependencies')
        end
      end

      def render_parent_link
        p(class: :@parent) do
          plain "#{I18n.t('cards.parent.child_of')} "
          a(href: view_context.card_path(@card.parent)) { @card.parent.title }
        end
      end

      def render_description
        section(class: :@story, id: 'description', tabindex: -1,
                data: { card_section: true }, aria: { label: 'Description' }) do
          if @card.description.present?
            div(class: :@description) { render Components::Markdown.new(@card.description) }
          else
            # An empty state names the next step rather than only the absence.
            p(class: %i[@description @description_empty]) do
              plain 'No description yet. '
              a(href: view_context.edit_card_path(@card)) { 'Add one' }
            end
          end
        end
      end

      def render_meta_aside
        aside(class: :@aside, id: 'card-sidebar', data: { sync_scroll: true },
              aria: { label: 'Card details and navigation' }) do
          render Components::Card::Panel.new(card: @card,
                                             actions: Card::Actions.new(@card, actor: Current.user))
          render_finish_prompt
          render_details
          render_sections
        end
      end

      def render_details
        details(id: 'card-summary', class: :@summary, open: true) do
          summary do
            plain 'Details'
            render Components::Card::Person.new(user: @card.assignee)
          end
          dl(class: :@meta_list) do
            number = @card.number || @card.id
            meta_item('ID') { copy_button(number, number, 'Copy card ID') }
            if @card.type.present?
              meta_item('Type') do
                span(class: :@type_icon, data: { type: @card.type }, aria: { hidden: 'true' })
                plain @card.type.capitalize
              end
            end
            meta_item('Assignee') { render Components::Card::Person.new(user: @card.assignee) }
            meta_item('Created by') { render Components::Card::Person.new(user: @card.creator) }
            meta_item('Created') do
              time(datetime: @card.created_at.iso8601, title: @card.created_at.to_fs(:long)) do
                @card.created_at.to_date.to_fs(:long)
              end
            end
            meta_item('Updated', timestamp(@card.activity_at))
            meta_item('Project', @card.project&.name || I18n.t('cards.parent.no_project'))
            meta_item('Organisation', @card.organisation.name)
            meta_item('Workflow', @card.workflow.name)
            if !(@card.source && transitions_newest_first.one?)
              meta_item('Moved here', time_in_state_label)
            end
            if (source = @card.source)
              meta_item('Source') { a(href: source.url, rel: 'noreferrer') { source.reference } }
            end
            render_parent_item
          end
        end
      end

      def render_sections
        details(id: 'card-sections', class: :@sections, open: true) do
          summary do
            plain 'On this card'
            span(data: { current_section: true, sync_preserve: true })
            icon(:down)
          end
          nav(aria: { label: 'On this card' }) do
            section_link('description', 'Description', :description)
            section_link('children', I18n.t('cards.children.title'), :children, children.size)
            section_link('blocked_by-list', I18n.t('cards.dependencies.blocked_by'),
                         :blocked, blockers.size)
            section_link('blocks-list', I18n.t('cards.dependencies.blocks'), :blocked, blocked.size)
            section_link('related', I18n.t('cards.related.title'), :related, related.size)
            section_link('comments', I18n.t('cards.comments.title'), :comments, comments.size)
            section_link('activity', I18n.t('cards.timeline.title'), :activity)
          end
        end
      end

      def section_link(id, label, glyph, count = nil)
        return if count&.zero? && id != 'comments'

        a(href: "##{id}", data: { sync_client_attrs: 'aria-current' }) do
          icon(glyph)
          span { label }
          small { count.to_s } if count
        end
      end

      # Left out for a card with children, which cannot have a parent.
      def render_parent_item
        return if children.any?

        meta_item(I18n.t('cards.parent.label')) do
          a(href: view_context.edit_card_parent_path(@card), class: :@meta_action) do
            I18n.t(@card.parent ? 'change' : 'set', scope: 'cards.parent')
          end
        end
      end

      # Moves and everything else that happened to the card — closes, reopens and their undos —
      # in one list, newest first. A move reads against the move before it, not the entry before
      # it, so a close in between never turns "Resumed in" into "Moved to".
      def render_history
        section(id: 'activity', tabindex: -1, data: { card_section: true },
                aria: { labelledby: 'activity-title' }) do
          h2(id: 'activity-title', data: { section_heading: true }) do
            I18n.t('cards.timeline.title')
          end
          ol(class: :@timeline) do
            timeline_entries.each do |entry, previous|
              next render_event_item(entry) if entry.is_a?(CardEvent)

              render_timeline_item(entry, previous)
            end
            render_import(@card.source) if @card.source
          end
        end
      end

      # [entry, the move before it] pairs, newest first. A close made by a move commits in the same
      # transaction, stamped a moment after it; at an equal time a move still comes first, so the
      # close always reads as what the move did, and moves keep their own order.
      def timeline_entries
        moves = transitions_newest_first.each_with_index.map do |t, i|
          [t, transitions_newest_first[i + 1]]
        end
        # A snapshot is placed directly in its starting status. Keep that placement as context
        # for the first local move, but show the import instead of a fictional creation or move.
        moves.pop if @card.source
        events = card_events.map { [it, nil] }
        (moves + events).sort_by do |entry, _|
          event = entry.is_a?(CardEvent)
          [entry.created_at, event ? 1 : 0, event ? 0 : entry.sort_key]
        end.reverse
      end

      def render_import(source)
        imported = source.dataset.imported_at
        li(class: :@timeline_item, data: { timeline_entry: 'import' }) do
          div(class: :@timeline_state) do
            span(class: :@timeline_verb) do
              I18n.t('cards.timeline.imported', provider: source.provider_label)
            end
            initial = transitions_newest_first.last
            render_state_badge(initial.status&.colour,
                               label: source.initial_status || timeline_label(initial))
          end
          div(class: :@timeline_meta) do
            time(datetime: imported.iso8601) { imported.to_fs(:long) }
          end
        end
      end

      def render_timeline_item(transition, previous)
        timeline_row(transition, actor: actor_for(transition)) do
          span(class: :@timeline_verb) { timeline_verb(transition, previous) }
          whitespace
          render_state_badge(transition.status&.colour, label: timeline_label(transition))
        end
      end

      # "Closed as Shipped", "Closed as Shipped on arrival", "Reopened", "Moved to project
      # Platform", and their undos. The outcome and the project are named as they were then: the
      # entry keeps their names by value.
      def render_event_item(event)
        actor = event.actor&.email_address || I18n.t('cards.timeline.system')
        timeline_row(event, actor:, kind: event.action) do
          key = event.undo? ? "#{event.action}_undo" : event.action
          next render_relocation(event, key) if event.action == 'relocate'
          next render_link_change(event) if event.details.key?('other_card_title')

          span(class: :@timeline_verb) { I18n.t(key, scope: 'cards.timeline') }
          if event.action == 'close'
            whitespace
            span(class: :@outcome_chip) do
              event.details['outcome_name'] || I18n.t('cards.timeline.no_outcome')
            end
            if event.on_arrival?
              whitespace
              span(class: :@timeline_verb) { I18n.t('cards.timeline.on_arrival') }
            end
          end
        end
      end

      # The project the card went to; a card taken out of its project has none to name.
      def render_relocation(event, key)
        project = event.details['to_project_name']
        if project.nil?
          span(class: :@timeline_verb) { I18n.t("#{key}_no_project", scope: 'cards.timeline') }
        else
          span(class: :@timeline_verb) { I18n.t(key, scope: 'cards.timeline') }
          whitespace
          span(class: :@project_chip) { project }
        end
      end

      # The other card, named as it was then: it may have been renamed or deleted since.
      def render_link_change(event)
        former = event.details['former_parent_title']
        verb = former ? 'changed_parent' : event.action
        verb = "#{verb}_undo" if event.undo?
        span(class: :@timeline_verb) { I18n.t(verb, scope: 'cards.timeline') }
        whitespace
        span(class: :@card_chip) { event.details['other_card_title'] }
        return if former.nil?

        whitespace
        span(class: :@timeline_verb) { I18n.t('cards.timeline.from_parent') }
        whitespace
        span(class: :@card_chip) { former }
      end

      def timeline_row(entry, actor:, kind: 'move', &)
        actor = I18n.t('cards.timeline.via', actor:, client: entry.client.upcase) if entry.client
        li(class: :@timeline_item, data: { timeline_entry: kind }) do
          div(class: :@timeline_state, data: { timeline_verb: true }, &)
          div(class: :@timeline_meta) do
            span(class: :@timeline_actor, data: { timeline_actor: true }) { actor }
            span(aria: { hidden: 'true' }) { '·' }
            time(
              datetime: entry.created_at.iso8601,
              title: entry.created_at.to_fs(:long)
            ) { timestamp(entry.created_at) }
          end
        end
      end

      # The status's own colour, and its label.
      def render_state_badge(colour, label:)
        span(class: :@badge, data: { colour: }) { label }
      end

      # Why and by whom, in the page itself: a tooltip on the badge reached neither touch nor
      # keyboard. A card closed with no session (a job, the console) has no closer to name.
      #
      # Each sentence is one key, so a translation can put the time anywhere in it. NUL marks the
      # place, since no stored name can contain one.
      def render_closure_note
        closed = @card.known_closed_at
        key = ['closure', ('by' if @card.closed_by), ('undated' if !closed)].compact.join('_')
        outcome = @card.outcome&.name || I18n.t('cards.timeline.no_outcome')
        person = person_label(@card.closed_by) if @card.closed_by
        before, marker, after = I18n.t(key, scope: 'cards.timeline', outcome:, person:, time: "\0")
                                    .partition("\0")

        p(class: :@closure_note) do
          plain before
          if marker.present?
            time(datetime: closed.iso8601, title: closed.to_fs(:long)) { timestamp(closed) }
          end
          plain after
        end
      end

      # What the move was, so a row reads as a sentence rather than a badge and a name. Pausing
      # and resuming are moves into and out of a Waiting status, but nobody thinks of them that
      # way. The oldest row is where the card started.
      def timeline_verb(transition, previous)
        key = if previous.nil? then 'created'
              elsif transition.metadata['undo_of'] then 'undo_move'
              elsif transition.status&.waiting? then 'paused'
              elsif previous.status&.waiting? then 'resumed'
              else 'moved'
              end
        I18n.t(key, scope: 'cards.timeline')
      end

      # Statuses are archived rather than destroyed, so a row can always name the one it moved to,
      # however long ago it stopped being used.
      def timeline_label(transition)
        transition.status&.label || I18n.t('cards.timeline.removed_status')
      end

      def person_label(user)
        user == Current.user ? I18n.t('cards.comments.you') : user.email_address
      end

      def timestamp(time)
        return nil if time.nil?

        I18n.t('cards.comments.ago', time: view_context.time_ago_in_words(time))
      end

      def time_in_state_label
        timestamp(@card.current_transition&.created_at || @card.created_at)
      end

      def transitions_newest_first
        @transitions_newest_first ||= @card.transitions.includes(status: :stage).reverse_order.to_a
      end

      def card_events = @card_events ||= @card.events.includes(:actor).to_a

      def comments = @comments ||= @card.comments.oldest_first.includes(:author).to_a

      def actors_by_id
        @actors_by_id ||= begin
          ids = transitions_newest_first.filter_map { it.metadata['actor_id'] }.uniq
          ids.empty? ? {} : User.where(id: ids).index_by(&:id)
        end
      end

      def actor_for(transition)
        id = transition.metadata['actor_id']
        actors_by_id[id]&.email_address || I18n.t('cards.timeline.system')
      end

      def meta_item(label, value = nil)
        dt { label }
        dd { block_given? ? yield : (value.presence || '—') }
      end
  end
end
