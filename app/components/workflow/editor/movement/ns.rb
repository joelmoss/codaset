# frozen_string_literal: true

module Components
  # The Movement panel: free or restricted, and under restricted movement the grid of allowed
  # moves with its quick presets.
  class Workflow::Editor::Movement < Workflow::Editor::Part
    prop :statuses, _Array(::Status)
    # `{ from_id => [to_id, ...] }` under restricted movement; nil under free.
    prop :allowed, _Nilable(Hash)

    MOVE_PRESETS = { 'all' => 'Allow everything',
                     'linear' => 'Next step, or back to any earlier one',
                     'none' => 'Clear' }.freeze

    def view_template
      section(class: :@panel, id: 'movement', aria: { labelledby: 'movement-title' }) do
        panel_head('movement-title', 'Movement', <<~_.squish) do
          Most teams leave this free. Restrict it when the order matters, such as a legal check
          that can't be skipped.
        _
          div(class: :@segmented, role: 'group', aria: { label: 'Movement' }) do
            { 'free' => 'Free', 'restricted' => 'Restricted' }.each do |movement, text|
              command_form('set_movement', movement:) do
                pressed = (@workflow.movement == movement).to_s
                button(type: 'submit', aria: { pressed: }) { text }
              end
            end
          end
        end
        @workflow.restricted? ? render_grid : render_free_note
      end
    end

    private

      def render_free_note
        p(class: :@free_note) do
          <<~_.squish
            Cards can move from any status to any other. Rules on a status, such as roles and
            assignees, still apply.
          _
        end
      end

      # From each row to each column. Every cell is its own form saying which way it goes, so two
      # people clicking one cell agree, and it works without the script.
      def render_grid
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
  end
end
