# frozen_string_literal: true

# A workflow's flow diagram, drawn on the server as one SVG from Workflow::FlowLayout's
# coordinates. Every position is an SVG attribute, never an inline style, which the CSP refuses;
# each status is an HTML node inside a `foreignObject`, so CSS still clamps long names and lays out
# its chips. A status's colour comes from `data-colour` (see lib/themes/tokens.css).
#
# Hovering or focusing a status traces it: the small web component in ns.js highlights the edges
# that touch it and the statuses at their other ends, reading `data-ends` on each edge.
module Components
  class Workflow::Flow < Application
    register_element :workflow_flow

    prop :workflow, ::Workflow
    prop :layout, ::Workflow::FlowLayout
    prop :open_counts, Hash, default: -> { {} }

    def view_template
      workflow_flow(class: :@base) do
        div(class: :@scroll) do
          render_svg
        end
        render_key
      end
    end

    private

      def render_svg
        width = @layout.width.ceil
        height = @layout.height.ceil
        svg(class: :@flow, width:, height:, viewBox: "0 0 #{width} #{height}", role: 'group',
            data: { flow: true }, aria: { label: "Flow diagram of #{@workflow.name}" }) do |s|
          @layout.boxes.each do |box|
            s.rect(x: box.x, y: box.y, width: box.width, height: box.height, rx: 12,
                   data: { part: 'stage' })
            s.text(x: box.x + 12, y: box.y + 17, data: { part: 'stage-name' }) { box.stage.name }
          end
          @layout.edges.each { render_edge(s, it) }
          @layout.terminals.each { render_terminal(s, it) }
          @layout.nodes.each { render_node(s, it) }
        end
      end

      def render_edge(svg, edge)
        svg.g(data: { edge: edge.kind, ends: edge.ends.join(' ') }) do
          svg.path(d: edge.path, data: { part: 'line' })
          svg.path(d: edge.head, data: { part: 'head' }) if edge.head
          if (label = edge.label)
            svg.text(x: label.x.round(1), y: label.y.round(1), text_anchor: label.anchor,
                     data: { part: 'label' }) { label.text == :pause ? 'Pause' : 'Resume' }
          end
        end
      end

      def render_terminal(svg, terminal)
        svg.g(data: { edge: 'fwd', ends: terminal.ends.join(' ') }) do
          if terminal.kind == :finish
            svg.circle(cx: terminal.x, cy: terminal.y, r: 7.5, data: { part: 'ring' })
            svg.circle(cx: terminal.x, cy: terminal.y, r: 4, data: { part: 'term' })
          else
            svg.circle(cx: terminal.x, cy: terminal.y, r: 5, data: { part: 'term' })
          end
          svg.text(x: terminal.x, y: terminal.y + (terminal.kind == :finish ? 24 : 22),
                   text_anchor: 'middle', data: { part: 'label' }) do
            terminal.kind == :finish ? 'Finished' : 'Start'
          end
        end
      end

      def render_node(svg, node)
        status = node.status
        svg.foreignObject(x: node.x.round(1), y: node.y.round(1), width: ::Workflow::FlowLayout::W,
                          height: @layout.node_height) do
          a(href: "#status-#{status.id}", class: :@node,
            data: { flow_node: true, status: status.id, colour: status.colour,
                    waiting: status.waiting? || nil },
            title: title_for(node)) do
            span(class: :@node_name) do
              span(class: :@dot)
              span(class: :@name) { status.name }
            end
            span(class: :@node_meta) do
              span(class: :@category) { meta_for(node) }
              span(class: :@open) { "#{@open_counts.fetch(status.id, 0)} open" }
            end
            span(class: :@chips) { chips_for(node).each { |(kind, text)| chip(kind, text) } }
          end
        end
      end

      def chip(kind, text)
        span(class: :@chip, data: { kind: }) { text }
      end

      def chips_for(node)
        status = node.status
        chips = []
        chips << [:warn, warning_text(node.warning)] if node.warning
        if (outcome = status.closes_with_outcome) && outcome.archived_at.nil?
          chips << [:win, "Closes as #{outcome.name}"]
        end
        chips << [:final, 'Final'] if status.final? && @layout.finish != status
        if node.folds_out || node.folds_in
          chips << [:any, if node.folds_out && node.folds_in then '↔ Any'
                          elsif node.folds_out then 'Any →'
                          else '← Any'
                          end]
        end
        chips
      end

      def meta_for(node)
        category = ::Status.human_category(node.status.category)
        stage = node.row == 1 && node.status.stage
        stage ? "#{category} · #{stage.name}" : category
      end

      def warning_text(warning)
        { cut_off: 'Cut off', no_way_out: 'No way out', no_way_in: 'No way in' }.fetch(warning)
      end

      def title_for(node)
        status = node.status
        count = @open_counts.fetch(status.id, 0)
        parts = ["#{status.label} (#{::Status.human_category(status.category)})",
                 "#{count} open #{'card'.pluralize(count)}"]
        parts << 'Final' if status.final?
        parts << warning_text(node.warning) if node.warning
        "#{parts.join(' · ')}. Click to edit it."
      end

      def render_key
        div(class: :@key) do
          key_item('fwd', @layout.restricted? ? 'Allowed move' : 'Advance')
          key_item('back', 'Sends back') if @layout.sends_back?
          key_item('pause', 'Pause and Resume') if @layout.bracket?
          if @layout.all_free?
            span(class: :@key_item) { 'Every move is allowed, which is the same as free movement.' }
          end
          if (count = @layout.warnings.size).positive?
            span(class: :@key_item, data: { kind: 'warn' }) do
              "#{count} #{'status'.pluralize(count)} can't be left or reached."
            end
          end
          span(class: :@key_item) do
            plain 'Close from any status as '
            @workflow.outcomes.active.in_order.each do |outcome|
              span(class: :@outcome, data: { success: outcome.success? }) { outcome.name }
            end
          end
        end
      end

      def key_item(kind, text)
        span(class: :@key_item) do
          svg(width: 30, height: 10, viewBox: '0 0 30 10', aria: { hidden: 'true' }) do |s|
            s.g(data: { edge: kind }) do
              s.path(d: 'M1,5 L23,5', data: { part: 'line' })
              s.path(d: 'M29,5 L22,1.4 L22,8.6 Z', data: { part: 'head' })
            end
          end
          plain text
        end
      end
  end
end
