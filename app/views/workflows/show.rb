# frozen_string_literal: true

module Views
  # The workflow editor: the flow diagram, then statuses, stages, outcomes and the workflow's
  # history. Every control is a small form posting one command to WorkflowEditsController, so it
  # works as plain HTML; show.js submits them in the background and morphs the page instead.
  #
  # The editable region sits inside <sync-stream>, so an edit by anyone, here or elsewhere,
  # refreshes it in place.
  class Workflows::Show < Application
    controller_variable :workflow, :statuses, :outcomes, :card_counts, :open_counts,
                        :outcome_counts, :projects, :events, :allowed, :roles, :admitted,
                        :manageable, :members, :holders

    def page_title = "#{@workflow.name} · Workflow"

    def view_template
      return render_editor if controller.sync_fragment?

      main(class: :@page) do
        nav(class: :@crumbs, aria: { label: 'Breadcrumb' }) do
          a(href: workflows_path) { 'Workflows' }
        end
        workflow_editor(class: :@editor_root) do
          p(class: :@notice, role: 'status', aria: { live: 'polite' }, data: { notice: true },
            hidden: true)
          render_editor
        end
      end
    end

    register_element :workflow_editor

    # What a linked copy may still change (ADR 0004): what is naturally per organisation, and
    # the link itself. Every other form is locked, by the same means as the read-only editor.
    LINKED_COMMANDS = %w[recolour_status set_role_holder set_sharing detach
                         accept_update].freeze

    DETACH_CONFIRM = 'Detach this workflow? It becomes yours to edit, and is no longer ' \
                     'offered updates. This cannot be undone.'

    SHARING = { 'private' => 'Private to this organisation',
                'organisations' => "Shared with its members' organisations",
                'public' => 'Public, in the gallery' }.freeze

    MOVE_PRESETS = { 'all' => 'Allow everything',
                     'linear' => 'Next step, or back to any earlier one',
                     'none' => 'Clear' }.freeze

    ICONS = {
      up: 'M4 10l4-4 4 4', down: 'M4 6l4 4 4-4',
      trash: 'M3 4.5h10M6.5 4.5V3h3v1.5M4.5 4.5l.6 8.5h5.8l.6-8.5'
    }.freeze

    private

      def render_editor
        render Components::Sync::Stream.new(subscription: { channel: 'Sync::BoardChannel' },
                                            heads: controller.sync_heads) do
          div(id: "workflow-#{@workflow.id}", class: :@editor) do
            render_read_only_notice if !@manageable
            render_link if @workflow.linked?
            editable do
              render_head
              render_flow
              render_statuses
              render_movement
              render_roles
              render_stages if @workflow.stages.any?
              render_outcomes
              render_categories
              render_history
            end
          end
        end
      end

      # ── Permission ─────────────────────────────────────────────────────────────────────────

      # The one place the editor answers who may edit (ADR 0004): every control sits in this
      # fieldset, which disables them all for someone who doesn't manage the organisation's
      # workflows, and the stylesheet hides the controls that only add or remove. The commands
      # refuse them regardless; this only stops offering what would be refused.
      def editable(&)
        fieldset(class: :@editable, disabled: !@manageable,
                 data: { editable: true, linked: @workflow.linked? || nil }, &)
      end

      def locked?(command) = @workflow.linked? && LINKED_COMMANDS.exclude?(command)

      def render_read_only_notice
        p(class: :@read_only, data: { read_only: true }) { t('workflows.read_only') }
      end

      # ── Linked copy ────────────────────────────────────────────────────────────────────────

      # Where a linked copy came from, whether an update is waiting, and Detach (ADR 0004).
      def render_link
        source = @workflow.source
        section(class: :@link, data: { linked: true }, aria: { label: 'Linked copy' }) do
          div(class: :@link_text) do
            p(class: :@link_title) { link_title(source) }
            p(class: :@link_detail) { link_detail(source) }
          end
          div(class: :@link_actions) do
            if @workflow.update_offered?
              a(href: workflow_update_path(@workflow), class: :@link_update) do
                "Review version #{source.version}"
              end
            end
            render_detach if @manageable
          end
        end
      end

      def link_title(source)
        return 'Linked to a workflow that no longer exists' if source.nil?

        "Linked to #{source.name} from #{source.organisation.name}"
      end

      def link_detail(source)
        locked = 'Only its colours and who holds each role are yours to change while it is linked.'
        if source.nil? || !source.offers_updates?
          "It works as it is, but won't be offered updates any more. #{locked}"
        elsif @workflow.update_offered?
          "#{source.name} has changed since version #{@workflow.source_version}. #{locked}"
        else
          "Up to date at version #{@workflow.source_version}. #{locked}"
        end
      end

      def render_detach
        form(action: workflow_edits_path(@workflow), method: 'post',
             data: { edit: 'detach', confirm: DETACH_CONFIRM }) do
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'command', value: 'detach')
          button(type: 'submit', class: :@button, data: { variant: 'quiet' }) { 'Detach…' }
        end
      end

      # ── Forms ──────────────────────────────────────────────────────────────────────────────

      # One command, posted by name with its fixed parameters as hidden fields. `data-edit` is
      # what show.js submits in the background.
      def command_form(command, klass: nil, **hidden, &)
        form(action: workflow_edits_path(@workflow), method: 'post', class: klass,
             data: { edit: command }) do
          input(type: 'hidden', name: 'authenticity_token',
                value: view_context.form_authenticity_token)
          input(type: 'hidden', name: 'command', value: command)
          hidden.each { |name, value| input(type: 'hidden', name: name.to_s, value:) }
          if locked?(command)
            fieldset(class: :@locked, disabled: true, &)
          else
            yield
          end
        end
      end

      def icon_button(label, icon, disabled: false, **)
        button(type: 'submit', class: :@icon_button, aria: { label: }, title: label,
               disabled:, **) { icon_svg(icon) }
      end

      def icon_svg(name)
        svg(viewBox: '0 0 16 16', width: 16, height: 16, fill: 'none', stroke: 'currentColor',
            stroke_width: 1.6, aria: { hidden: true }) do |s|
          s.path(d: ICONS.fetch(name), stroke_linecap: 'round', stroke_linejoin: 'round')
        end
      end

      # ── Head and flow ──────────────────────────────────────────────────────────────────────

      def render_head
        header(class: :@head) do
          command_form('rename_workflow', klass: :@name_form) do
            input(type: 'text', name: 'name', value: @workflow.name, required: true,
                  class: :@workflow_name, aria: { label: 'Workflow name' },
                  data: { autosubmit: true })
          end
          p(class: :@used_by) do
            if @projects.empty?
              plain 'Not used by a project yet.'
            else
              plain 'Used by '
              @projects.each_with_index do |project, index|
                plain(index == @projects.size - 1 ? ' and ' : ', ') if index.positive?
                a(href: cards_path(project_id: project.id)) { project.name }
              end
              plain '. Changes apply to all of them at once.'
            end
          end
          render_sharing
        end
      end

      # Who may make a linked copy (ADR 0004). Per organisation, so a linked copy sets it too.
      def render_sharing
        command_form('set_sharing', klass: :@sharing) do
          label(for: 'workflow-sharing', class: :@sharing_label) { 'Sharing' }
          select(id: 'workflow-sharing', name: 'sharing', class: :@inline_select,
                 data: { autosubmit: true }) do
            SHARING.each do |value, text|
              option(value:, selected: @workflow.sharing == value) { text }
            end
          end
        end
      end

      def render_flow
        layout = ::Workflow::FlowLayout.new(@statuses, allowed: @allowed)
        section(class: :@panel, id: 'flow', aria: { labelledby: 'flow-title' }) do
          panel_head('flow-title', 'Flow', flow_description) do
            span(class: :@hint) { 'Hover a status to trace it. Click it to edit it.' }
          end
          render Components::Workflow::Flow.new(workflow: @workflow, layout:,
                                                open_counts: @open_counts)
        end
      end

      def flow_description
        if @workflow.restricted?
          <<~TEXT.squish
            Every move this workflow allows. Movement is restricted, so a card can only go where
            an arrow leads.
          TEXT
        else
          <<~TEXT.squish
            The path Advance takes through this workflow. Movement is free, so a card can also go
            straight to any status.
          TEXT
        end
      end

      def panel_head(id, title, description, &)
        div(class: :@panel_head) do
          div do
            h2(id:) { title }
            p { description }
          end
          div(class: :@panel_tools, &) if block_given?
        end
      end

      # ── Statuses ───────────────────────────────────────────────────────────────────────────

      def render_statuses
        staged = @workflow.stages.any?
        section(class: :@panel, id: 'statuses', aria: { labelledby: 'statuses-title' }) do
          panel_head('statuses-title', 'Statuses', <<~TEXT.squish) do
            Name them however your team talks, in the order they sit on the board. Each one has a
            category, which tells Codaset what Advance, Pause and finishing mean.
          TEXT
            command_form('set_stages', enabled: staged ? '0' : '1') do
              button(type: 'submit', class: :@switch, role: 'switch',
                     aria: { checked: staged.to_s }) do
                span(class: :@track)
                plain 'Group into stages'
              end
            end
          end

          ol(class: :@rows, data: { staged: staged || nil }) do
            @statuses.each_with_index { |status, index| render_status_row(status, index, staged) }
          end
          render_add_status(staged)
        end
      end

      def render_status_row(status, index, staged)
        count = @card_counts.fetch(status.id, 0)
        li(id: "status-#{status.id}", class: :@row, data: { status_row: true }) do
          div(class: :@row_main) do
            render_colour_picker(status)
            command_form('rename_status', klass: :@grow, status_id: status.id) do
              input(type: 'text', name: 'name', value: status.name, required: true,
                    class: :@inline_input, aria: { label: 'Status name' },
                    data: { autosubmit: true })
            end
            command_form('change_status_category', status_id: status.id) do
              select(name: 'category', class: :@inline_select, aria: { label: 'Category' },
                     data: { autosubmit: true, cards: count,
                             confirm: category_warning(status, count) }) do
                ::Status.categories.each_key do |category|
                  option(value: category, selected: category == status.category) do
                    ::Status.human_category(category)
                  end
                end
              end
            end
            render_stage_select(status) if staged
            span(class: :@count) { "#{count} #{'card'.pluralize(count)}" }
            div(class: :@tools) do
              command_form('move_status', status_id: status.id, offset: -1) do
                icon_button("Move #{status.name} left", :up, disabled: index.zero?)
              end
              command_form('move_status', status_id: status.id, offset: 1) do
                icon_button("Move #{status.name} right", :down,
                            disabled: index == @statuses.size - 1)
              end
              render_delete(status, count)
            end
          end
          render_status_rules(status)
        end
      end

      def category_warning(status, count)
        return if count.zero?

        "#{status.name} holds #{count} #{'card'.pluralize(count)}. Changing its category moves " \
          'nothing, but changes what Advance, Pause and finishing mean for them.'
      end

      # The swatch opens a popover of the ten colours, each a submit button of one form.
      def render_colour_picker(status)
        popover = "colours-#{status.id}"
        button(type: 'button', class: :@swatch, data: { colour: status.colour },
               popovertarget: popover,
               aria: { label: "Colour of #{status.name}: #{status.colour}" })
        div(id: popover, popover: 'auto', class: :@colours) do
          command_form('recolour_status', klass: :@colour_grid, status_id: status.id) do
            ::Status::COLOURS.each do |colour|
              button(type: 'submit', name: 'colour', value: colour, class: :@colour,
                     data: { colour: }, aria: { label: colour, pressed: colour == status.colour })
            end
          end
        end
      end

      def render_stage_select(status)
        command_form('set_status_stage', status_id: status.id) do
          select(name: 'stage_id', class: :@inline_select, aria: { label: 'Stage' },
                 data: { autosubmit: true }) do
            option(value: '', selected: status.stage_id.nil?) { 'No stage' }
            @workflow.stages.each do |stage|
              option(value: stage.id, selected: stage.id == status.stage_id) { stage.name }
            end
          end
        end
      end

      # What a status does beyond holding cards: final (Done only), and closing arriving cards.
      def render_status_rules(status)
        div(class: :@rules) do
          if status.done?
            command_form('set_status_final', status_id: status.id,
                                             final: status.final? ? '0' : '1') do
              button(type: 'submit', class: :@switch, role: 'switch',
                     aria: { checked: status.final?.to_s }) do
                span(class: :@track)
                plain 'Final: cards here have finished the workflow'
              end
            end
          end
          command_form('set_status_closes_with', klass: :@rule, status_id: status.id) do
            label(for: "closes-#{status.id}") { 'Close cards that arrive here as' }
            select(id: "closes-#{status.id}", name: 'outcome_id', class: :@inline_select,
                   data: { autosubmit: true }) do
              option(value: '', selected: status.closes_with_outcome_id.nil?) { "Don't close them" }
              @outcomes.each do |outcome|
                option(value: outcome.id, selected: outcome.id == status.closes_with_outcome_id) do
                  outcome.name
                end
              end
            end
          end
          render_card_limit(status)
          render_assignee_rule(status)
          render_role_chips(status)
        end
      end

      # How many of one project's open cards the status holds before a move in warns, or blocks.
      # Blank means no limit, which also leaves nothing to warn or block.
      def render_card_limit(status)
        command_form('set_status_card_limit', klass: :@rule, status_id: status.id) do
          label(for: "limit-#{status.id}") { 'Card limit' }
          input(id: "limit-#{status.id}", type: 'number', name: 'card_limit', min: 1, step: 1,
                value: status.card_limit, placeholder: 'None', inputmode: 'numeric',
                class: %i[@inline_input @limit_input], data: { autosubmit: true })
          select(name: 'blocks', class: :@inline_select, disabled: status.card_limit.nil?,
                 aria: { label: "What happens past #{status.name}'s limit" },
                 data: { autosubmit: true }) do
            option(value: '0', selected: !status.card_limit_blocks) { 'warns past it' }
            option(value: '1', selected: status.card_limit_blocks) { 'blocks moves past it' }
          end
        end
      end

      def render_assignee_rule(status)
        required = status.requires_assignee
        command_form('set_status_requires_assignee', status_id: status.id,
                                                     required: required ? '0' : '1') do
          button(type: 'submit', class: :@switch, role: 'switch', aria: { checked: required.to_s },
                 data: { rule: 'assignee' }) do
            span(class: :@track)
            plain 'Cards need an assignee first'
          end
        end
      end

      # Who may move cards in: Anyone, or any of the workflow's roles. Each chip is a form posting
      # the set of roles clicking it would leave, so it works without the script.
      def render_role_chips(status)
        admitted = @admitted.fetch(status.id, [])
        div(class: :@rule, role: 'group',
            aria: { label: "Who can move cards into #{status.name}" }) do
          span(class: :@rule_label) { 'Who can move cards here' }
          div(class: :@chips) do
            role_chip(status, 'Anyone', [], pressed: admitted.empty?)
            @roles.each do |role|
              on = admitted.include?(role.id)
              role_chip(status, role.name, on ? admitted - [role.id] : admitted + [role.id],
                        pressed: on)
            end
          end
        end
      end

      def role_chip(status, text, role_ids, pressed:)
        command_form('set_status_roles', status_id: status.id) do
          role_ids.each { input(type: 'hidden', name: 'role_ids[]', value: it) }
          button(type: 'submit', class: :@chip, aria: { pressed: pressed.to_s },
                 data: { role_chip: true }) { text }
        end
      end

      # A status with no cards goes at once. One with cards opens a dialog asking where they go,
      # preselecting the first status of the same category.
      def render_delete(status, count)
        if count.zero?
          command_form('delete_status', status_id: status.id) do
            icon_button("Delete #{status.name}", :trash, disabled: @statuses.one?)
          end
          return
        end

        dialog_id = "delete-#{status.id}"
        button(type: 'button', class: :@icon_button, popovertarget: dialog_id,
               aria: { label: "Delete #{status.name}" }, title: "Delete #{status.name}") do
          icon_svg(:trash)
        end
        others = @statuses - [status]
        preselected = others.find { it.category == status.category } || others.first
        div(id: dialog_id, popover: 'auto', class: :@dialog, role: 'dialog',
            aria: { labelledby: "#{dialog_id}-title" }) do
          command_form('delete_status', status_id: status.id) do
            h2(id: "#{dialog_id}-title") { "Delete #{status.name}?" }
            p do
              plain "#{count} #{count == 1 ? 'card is' : 'cards are'} in it. Choose where " \
                    "#{count == 1 ? 'it goes' : 'they go'}. Card history keeps the name " \
                    "#{status.name}."
            end
            label(for: "#{dialog_id}-destination") { "Move #{count == 1 ? 'it' : 'them'} to" }
            select(id: "#{dialog_id}-destination", name: 'destination_id',
                   class: :@select) do
              others.each do |other|
                option(value: other.id, selected: other == preselected) do
                  "#{other.label} (#{::Status.human_category(other.category)})"
                end
              end
            end
            div(class: :@dialog_actions) do
              button(type: 'button', class: :@button, popovertarget: dialog_id,
                     popovertargetaction: 'hide') { 'Cancel' }
              button(type: 'submit', class: %i[@button @danger]) do
                "Delete and move #{count} #{'card'.pluralize(count)}"
              end
            end
          end
        end
      end

      def render_add_status(staged)
        command_form('add_status', klass: :@add_form) do
          input(type: 'text', name: 'name', required: true, placeholder: 'New status',
                class: :@input, aria: { label: 'New status name' })
          select(name: 'category', class: :@select, aria: { label: 'Category' }) do
            ::Status.categories.each_key do |category|
              option(value: category, selected: category == 'in_progress') do
                ::Status.human_category(category)
              end
            end
          end
          if staged
            select(name: 'stage_id', class: :@select, aria: { label: 'Stage' }) do
              option(value: '') { 'No stage' }
              @workflow.stages.each { |stage| option(value: stage.id) { stage.name } }
            end
          end
          button(type: 'submit', class: :@button) { 'Add status' }
        end
      end

      # ── Movement ───────────────────────────────────────────────────────────────────────────

      def render_movement
        section(class: :@panel, id: 'movement', aria: { labelledby: 'movement-title' }) do
          panel_head('movement-title', 'Movement', <<~TEXT.squish) do
            Most teams leave this free. Restrict it when the order matters, such as a legal check
            that can't be skipped.
          TEXT
            div(class: :@segmented, role: 'group', aria: { label: 'Movement' }) do
              { 'free' => 'Free', 'restricted' => 'Restricted' }.each do |movement, text|
                command_form('set_movement', movement:) do
                  pressed = (@workflow.movement == movement).to_s
                  button(type: 'submit', aria: { pressed: }) { text }
                end
              end
            end
          end
          @workflow.restricted? ? render_move_grid : render_free_note
        end
      end

      def render_free_note
        p(class: :@free_note) do
          plain <<~TEXT.squish
            Cards can move from any status to any other. Rules on a status, such as roles and
            assignees, still apply.
          TEXT
        end
      end

      # From each row to each column. Every cell is its own form saying which way it goes, so two
      # people clicking one cell agree, and it works without the script.
      def render_move_grid
        div(class: :@presets) do
          span { 'Quick set:' }
          MOVE_PRESETS.each do |preset, text|
            command_form('set_move_preset', preset:) do
              button(type: 'submit', class: %i[@button @small]) { text }
            end
          end
        end
        div(class: :@grid_wrap) do
          table(class: :@grid) do
            caption(class: :@visually_hidden) { 'Allowed moves, from each row to each column' }
            thead do
              tr do
                th(class: :@corner, scope: 'col') { 'From ↓ To →' }
                @statuses.each do |to|
                  th(scope: 'col') { span(class: :@vertical) { grid_label(to) } }
                end
              end
            end
            tbody { @statuses.each { render_grid_row(it) } }
          end
        end
      end

      def render_grid_row(from)
        allowed = Array(@allowed&.fetch(from.id, nil))
        tr do
          th(scope: 'row') { grid_label(from) }
          @statuses.each do |to|
            next td(class: :@self) if to == from

            on = allowed.include?(to.id)
            td do
              command_form('set_allowed_move', from_status_id: from.id, to_status_id: to.id,
                                               allowed: on ? '0' : '1') do
                button(type: 'submit', class: :@cell, title: "#{from.label} → #{to.label}",
                       aria: { pressed: on.to_s, label: "#{from.label} to #{to.label}" },
                       data: { move: "#{from.id} #{to.id}" }) { span }
              end
            end
          end
        end
      end

      def grid_label(status)
        span(class: :@grid_label) do
          span(class: :@legend_dot, data: { colour: status.colour })
          plain status.label
        end
      end

      # ── Roles ──────────────────────────────────────────────────────────────────────────────

      # The workflow's own roles, which a status's entry rules name, and who holds each one in the
      # organisation that owns the workflow (ADR 0004). A linked copy takes its roles from its
      # source, but who holds them is its own organisation's choice.
      def render_roles
        section(class: :@panel, id: 'roles', aria: { labelledby: 'roles-title' }) do
          panel_head('roles-title', 'Roles', <<~TEXT.squish)
            The responsibilities this workflow names, such as Legal or Approver, and who in
            #{@workflow.organisation.name} holds each one. A status can let only people holding
            one of them move cards in.
          TEXT
          if @roles.empty?
            p(class: :@empty) { 'No roles yet. Without any, anybody can move cards anywhere.' }
          else
            ol(class: :@rows) { @roles.each { render_role_row(it) } }
          end
          command_form('add_role', klass: :@add_form) do
            input(type: 'text', name: 'name', required: true, placeholder: 'New role',
                  class: :@input, aria: { label: 'New role name' })
            button(type: 'submit', class: :@button) { 'Add role' }
          end
        end
      end

      def render_role_row(role)
        count = @admitted.count { |_, role_ids| role_ids.include?(role.id) }
        li(class: :@row, id: "role-#{role.id}") do
          div(class: :@row_main) do
            command_form('rename_role', klass: :@grow, role_id: role.id) do
              input(type: 'text', name: 'name', value: role.name, required: true,
                    class: :@inline_input, aria: { label: 'Role name' },
                    data: { autosubmit: true })
            end
            span(class: :@count) { "#{count} #{'status'.pluralize(count)}" }
            div(class: :@tools) do
              command_form('remove_role', role_id: role.id) do
                icon_button("Remove #{role.name}", :trash)
              end
            end
          end
          render_role_holders(role)
        end
      end

      # Every member of the organisation as a chip, pressed for those holding the role. Each chip
      # is a form posting what clicking it would do, so it works without the script.
      def render_role_holders(role)
        holders = @holders.fetch(role.id, [])
        div(class: :@rules) do
          div(class: :@rule, role: 'group', aria: { label: "Who holds #{role.name}" }) do
            span(class: :@rule_label) { 'Held by' }
            div(class: :@chips) do
              @members.each do |user|
                held = holders.include?(user.id)
                command_form('set_role_holder', role_id: role.id, user_id: user.id,
                                                held: held ? '0' : '1') do
                  button(type: 'submit', class: :@chip, aria: { pressed: held.to_s },
                         data: { holder_chip: true }) { user.email_address }
                end
              end
            end
            span(class: :@rule_label) { 'Nobody yet' } if holders.empty? && !@manageable
          end
        end
      end

      # ── Stages ─────────────────────────────────────────────────────────────────────────────

      def render_stages
        stages = @workflow.stages.to_a
        section(class: :@panel, id: 'stages', aria: { labelledby: 'stages-title' }) do
          panel_head('stages-title', 'Stages', <<~TEXT.squish)
            A stage groups the statuses that sit side by side on the board under one heading. It
            is never a position: removing one leaves its statuses where they are.
          TEXT
          ol(class: :@rows) do
            stages.each_with_index do |stage, index|
              li(class: :@row, id: "stage-#{stage.id}") do
                div(class: :@row_main) do
                  command_form('rename_stage', klass: :@grow, stage_id: stage.id) do
                    input(type: 'text', name: 'name', value: stage.name, required: true,
                          class: :@inline_input, aria: { label: 'Stage name' },
                          data: { autosubmit: true })
                  end
                  count = @statuses.count { it.stage_id == stage.id }
                  span(class: :@count) { "#{count} #{'status'.pluralize(count)}" }
                  div(class: :@tools) do
                    command_form('move_stage', stage_id: stage.id, offset: -1) do
                      icon_button("Move #{stage.name} up", :up, disabled: index.zero?)
                    end
                    command_form('move_stage', stage_id: stage.id, offset: 1) do
                      icon_button("Move #{stage.name} down", :down,
                                  disabled: index == stages.size - 1)
                    end
                    command_form('remove_stage', stage_id: stage.id) do
                      icon_button("Remove #{stage.name} (its statuses stay)", :trash)
                    end
                  end
                end
              end
            end
          end
          command_form('add_stage', klass: :@add_form) do
            input(type: 'text', name: 'name', required: true, placeholder: 'New stage',
                  class: :@input, aria: { label: 'New stage name' })
            button(type: 'submit', class: :@button) { 'Add stage' }
          end
        end
      end

      # ── Outcomes ───────────────────────────────────────────────────────────────────────────

      def render_outcomes
        section(class: :@panel, id: 'outcomes', aria: { labelledby: 'outcomes-title' }) do
          panel_head('outcomes-title', 'Outcomes', <<~TEXT.squish)
            The reasons a card can be closed for. Closing is separate from status, so a closed card
            keeps its place and reopening restores it.
          TEXT
          ol(class: :@rows) do
            @outcomes.each { render_outcome_row(it) }
          end
          command_form('add_outcome', klass: :@add_form) do
            input(type: 'text', name: 'name', required: true, placeholder: 'New outcome',
                  class: :@input, aria: { label: 'New outcome name' })
            button(type: 'submit', class: :@button) { 'Add outcome' }
          end
        end
      end

      def render_outcome_row(outcome)
        count = @outcome_counts.fetch(outcome.id, 0)
        li(class: :@row, id: "outcome-#{outcome.id}") do
          div(class: :@row_main) do
            command_form('rename_outcome', klass: :@grow, outcome_id: outcome.id) do
              input(type: 'text', name: 'name', value: outcome.name, required: true,
                    class: :@inline_input, aria: { label: 'Outcome name' },
                    data: { autosubmit: true })
            end
            div(class: :@segmented, role: 'group', aria: { label: "#{outcome.name} counts as" }) do
              [[true, 'Success'], [false, 'Not a success']].each do |value, text|
                command_form('set_outcome_success', outcome_id: outcome.id,
                                                    success: value ? '1' : '0') do
                  button(type: 'submit', aria: { pressed: (outcome.success? == value).to_s }) do
                    text
                  end
                end
              end
            end
            span(class: :@count) { "#{count} #{'card'.pluralize(count)}" }
            div(class: :@tools) do
              command_form('remove_outcome', outcome_id: outcome.id) do
                icon_button("Remove #{outcome.name}", :trash, disabled: @outcomes.one?)
              end
            end
          end
        end
      end

      # ── Categories and history ─────────────────────────────────────────────────────────────

      def render_categories
        section(class: :@panel, aria: { labelledby: 'categories-title' }) do
          panel_head('categories-title', 'What the categories do', <<~TEXT.squish)
            The five categories are fixed. They are how Codaset understands any workflow, whatever
            its statuses are called.
          TEXT
          dl(class: :@legend) do
            ::Status.categories.each_key do |category|
              div do
                dt do
                  span(class: :@legend_dot,
                       data: { colour: ::Status::DEFAULT_COLOURS.fetch(category.to_sym) })
                  plain ::Status.human_category(category)
                end
                dd { t("statuses.category_hints.#{category}") }
              end
            end
          end
        end
      end

      def t(...) = I18n.t(...)

      def render_history
        section(class: :@panel, id: 'history', aria: { labelledby: 'history-title' },
                data: { history: true }) do
          panel_head('history-title', 'History', 'Every change to this workflow, newest first.')
          if @events.empty?
            p(class: :@empty) { 'No changes yet.' }
          else
            ol(class: :@history) do
              @events.each do |event|
                li(id: "event-#{event.id}") do
                  span do
                    strong { event.actor&.email_address || 'Codaset' }
                    plain " #{event.description}"
                  end
                  time(datetime: event.created_at.iso8601, title: event.created_at.to_fs(:long)) do
                    "#{view_context.time_ago_in_words(event.created_at)} ago"
                  end
                end
              end
            end
          end
        end
      end
  end
end
