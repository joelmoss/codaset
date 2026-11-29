# frozen_string_literal: true

module Components
  # The Statuses panel: a row per status with its name, colour, category, stage, order and delete,
  # and under it what the status does beyond holding cards. Then the form adding one.
  class Workflow::Editor::Statuses < Workflow::Editor::Part
    prop :statuses, _Array(::Status)
    prop :outcomes, _Array(::Outcome)
    prop :roles, _Array(::Role)
    prop :card_counts, Hash
    # `{ status_id => [role_id, ...] }`: the roles each status lets move cards in.
    prop :admitted, Hash

    def view_template
      staged = @workflow.stages.any?
      section(class: :@panel, id: 'statuses', aria: { labelledby: 'statuses-title' }) do
        panel_head('statuses-title', 'Statuses', <<~_.squish) do
          Name them however your team talks, in the order they sit on the board. Each one has a
          category, which tells Codaset what Advance, Pause and finishing mean.
        _
          command_form('set_stages', enabled: staged ? '0' : '1') do
            button(type: 'submit', class: :@switch, role: 'switch',
                   aria: { checked: staged.to_s }) do
              span(class: :@track)
              plain 'Group into stages'
            end
          end
        end

        ol(class: :@rows, data: { staged: staged || nil }) do
          @statuses.each_with_index { |status, index| render_row(status, index, staged) }
        end
        render_add(staged)
      end
    end

    private

      def render_row(status, index, staged)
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
          render_rules(status)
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
      def render_rules(status)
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
              "#{count} #{count == 1 ? 'card is' : 'cards are'} in it. Choose where " \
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

      def render_add(staged)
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
  end
end
