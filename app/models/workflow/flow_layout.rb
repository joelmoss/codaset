# frozen_string_literal: true

# Where everything in a workflow's flow diagram goes: plain coordinates, worked out from the
# workflow alone, so the editor's Components::Workflow::Flow only draws. Ported from the prototype's
# `flowModel` and `renderFlow` (`prototype/customisable-workflows` branch).
#
# Statuses run left to right in board order, with extra room wherever the stage changes. Waiting
# statuses sit on a second row underneath. Stages box their statuses.
#
# - Free movement (`allowed: nil`) draws the path Advance takes: each status to the next one after
#   it that is not Triage, plus a Pause and Resume bracket between the In progress statuses and the
#   Waiting row.
# - Restricted movement (`allowed: { from_id => [to_id, ...] }`) draws every allowed move. A status
#   that can reach, or be reached from, every other folds those arrows into a chip, keeping only the
#   ones to its neighbours. It also flags statuses cards cannot leave ("No way out") or reach ("No
#   way in"), which is the diagram doubling as a check.
#
# Everything is positioned by coordinates the component writes as SVG attributes: the app's CSP
# refuses inline styles.
class Workflow::FlowLayout
  W = 148
  H = 64
  TALL = 80
  GAP = 38
  STAGE_GAP = 18
  PAD = 20
  LEAD = 52
  TAIL = 78
  STAGE_HEAD = 26
  ROW_GAP = 66

  # The server cannot measure text, so a name's width is estimated from the 12.5px semibold face
  # the node uses. Overestimating only costs a taller node; the CSS clamps to two lines anyway.
  CHAR_WIDTH = 7.2

  Node = Data.define(:status, :x, :y, :row, :index, :warning, :folds_out, :folds_in)
  Edge = Data.define(:kind, :ends, :path, :head, :label)
  Label = Data.define(:x, :y, :text, :anchor)
  Box = Data.define(:stage, :x, :y, :width, :height)
  Terminal = Data.define(:kind, :x, :y, :ends)

  attr_reader :statuses, :spine, :waits, :nodes, :edges, :boxes, :terminals, :width, :height,
              :node_height, :warnings

  def initialize(statuses, allowed: nil)
    @statuses = statuses.to_a
    @allowed = allowed
    @ids = @statuses.map(&:id)
    @waits, @spine = @statuses.partition(&:waiting?)
    if @spine.empty?
      @spine = @waits
      @waits = []
    end
    @node_height = @statuses.any? { it.name.length * CHAR_WIDTH > W - 35 } ? TALL : H
    @edges = []
    @terminals = []
    layout
  end

  def restricted? = !@allowed.nil?

  # The statuses a card in this one may move to, under restricted movement.
  def out_of(id) = Array(@allowed&.fetch(id, nil)).select { it != id && @ids.include?(it) }

  def anywhere?(id) = @anywhere.include?(id)
  def from_anywhere?(id) = @from_anywhere.include?(id)

  # Every move is allowed, which is the same as free movement.
  def all_free? = restricted? && @ids.size >= 3 && @ids.all? { anywhere?(it) }

  def sends_back? = @edges.any? { it.kind == :back }
  def bracket? = @bracket

  # The final status at the end of the main row, which the "Finished" mark follows.
  attr_reader :finish

  private

    def layout
      @anywhere, @from_anywhere = folding
      @warnings = restricted? ? cut_off : {}
      @pos = {}
      place_spine
      @finish = @spine.last if @spine.last&.final?
      @width = @x + (@finish ? TAIL : 0) + PAD

      drawn = model_edges.reject { it[:folds] && !adjacent?(it) }
      place_rows(drawn)
      place_waits(drawn)
      @height = (@waits.any? ? @y1 + @node_height + waits_below(drawn) : @spine_bottom) + PAD

      draw(drawn)
      draw_bracket if @bracket
      draw_terminals
      @boxes = stage_boxes
      @nodes = (@spine + @waits).map do |status|
        q = @pos.fetch(status.id)
        Node.new(status:, x: q[:x], y: q[:row].zero? ? @y0 : @y1, row: q[:row], index: q[:i],
                 warning: @warnings[status.id], folds_out: anywhere?(status.id),
                 folds_in: from_anywhere?(status.id))
      end
    end

    def folding
      return [Set.new, Set.new] if !restricted? || @ids.size < 3

      anywhere = @ids.select { |id| @ids.all? { it == id || out_of(id).include?(it) } }
      from = @ids.select { |id| @ids.all? { it == id || out_of(it).include?(id) } }
      [anywhere.to_set, from.to_set]
    end

    def cut_off
      @statuses.each_with_object({}) do |status, warnings|
        id = status.id
        no_out = out_of(id).empty? && !status.final? && status.closes_with_outcome_id.nil?
        no_in = @ids.none? { it != id && out_of(it).include?(id) } && id != @ids.first &&
                !status.triage?
        next if !no_out && !no_in

        warnings[id] = if no_out && no_in then :cut_off
                       elsif no_out then :no_way_out
                       else :no_way_in
                       end
      end
    end

    def model_edges
      if restricted?
        @ids.flat_map do |id|
          out_of(id).map { { from: id, to: it, folds: anywhere?(id) || from_anywhere?(it) } }
        end
      else
        @spine.each_with_index.filter_map do |status, index|
          target = @spine.drop(index + 1).find { !it.triage? }
          target && { from: status.id, to: target.id, folds: false }
        end
      end
    end

    def place_spine
      @x = PAD + LEAD
      previous = nil
      @spine.each_with_index do |status, index|
        @x += GAP + (status.stage_id == previous ? 0 : STAGE_GAP) if index.positive?
        @pos[status.id] = { x: @x, i: index, row: 0 }
        @x += W
        previous = status.stage_id
      end
    end

    def cx(id) = @pos.fetch(id)[:x] + (W / 2.0)
    def span(edge) = @pos.fetch(edge[:to])[:i] - @pos.fetch(edge[:from])[:i]
    def spine_ids = @spine_ids ||= @spine.to_set(&:id)
    def same_row0?(edge) = spine_ids.include?(edge[:from]) && spine_ids.include?(edge[:to])

    def adjacent?(edge)
      @pos[edge[:from]] && @pos[edge[:to]] && span(edge).abs == 1
    end

    def arc_height(span) = 24 + (13 * (span - 2).clamp(..6))

    def place_rows(edges)
      top = edges.select { same_row0?(it) && span(it) > 1 }.map { arc_height(span(it)) }.max || 0
      backward = edges.select { |edge| same_row0?(edge) && span(edge) < -1 }
      below = backward.map { arc_height(-span(it)) }.max || 0
      staged = @spine.any?(&:stage_id)
      @y0 = PAD + [top.positive? ? top + 8 : 0, staged ? STAGE_HEAD : 0].max
      @spine_bottom = @y0 + @node_height + [below, staged ? 10 : 0].max
      @y1 = @spine_bottom + ROW_GAP
    end

    # The Waiting row sits under the statuses it connects to: the In progress ones when movement is
    # free, whichever it has moves to and from when restricted.
    def place_waits(edges)
      @started = @spine.select(&:in_progress?)
      @bracket = !restricted? && @waits.any? && @started.any?
      return if @waits.empty?

      wait_ids = @waits.to_set(&:id)
      linked = if restricted?
                 @spine.select do |status|
                   edges.any? do |edge|
                     (edge[:from] == status.id && wait_ids.include?(edge[:to])) ||
                       (edge[:to] == status.id && wait_ids.include?(edge[:from]))
                   end
                 end
               else
                 @started
               end
      anchor = linked.any? ? linked : @spine
      centres = anchor.map { cx(it.id) }
      mid = (centres.min + centres.max) / 2.0
      row_width = (@waits.size * W) + ((@waits.size - 1) * GAP)
      wx = [PAD + LEAD, mid - (row_width / 2.0)].max
      @waits.each_with_index do |status, j|
        @pos[status.id] = { x: wx + (j * (W + GAP)), i: j, row: 1 }
      end
      @width = [@width, wx + row_width + PAD].max
    end

    def waits_below(edges)
      arcs = edges.select do |edge|
        @pos[edge[:from]][:row] == 1 && @pos[edge[:to]][:row] == 1 && span(edge).abs > 1
      end
      arcs.map { arc_height(span(it).abs) }.max || 0
    end

    def draw(edges)
      pairs = edges.to_set { [it[:from], it[:to]] }
      edges.each do |edge|
        a = @pos.fetch(edge[:from])
        b = @pos.fetch(edge[:to])
        ends = [edge[:from], edge[:to]]
        if a[:row] == b[:row]
          draw_same_row(edge, a, b, ends, pairs.include?([edge[:to], edge[:from]]))
        elsif a[:row].zero?
          x1 = cx(edge[:from]) - 10
          x2 = cx(edge[:to]) - 10
          ya = @y0 + @node_height
          yb = @y1
          dy = (yb - ya) / 2.0
          add(:fwd, ends, "M#{r x1},#{r ya} C#{r x1},#{r ya + dy} #{r x2},#{r yb - dy} " \
                          "#{r x2},#{r yb - 5}", x2, yb, Math::PI / 2)
        else
          x1 = cx(edge[:from]) + 10
          x2 = cx(edge[:to]) + 10
          ya = @y1
          yb = @y0 + @node_height
          dy = (ya - yb) / 2.0
          add(:fwd, ends, "M#{r x1},#{r ya} C#{r x1},#{r ya - dy} #{r x2},#{r yb + dy} " \
                          "#{r x2},#{r yb + 5}", x2, yb, -Math::PI / 2)
        end
      end
    end

    def draw_same_row(edge, from, to, ends, two_way)
      top = from[:row].zero? ? @y0 : @y1
      d = to[:i] - from[:i]
      if d.abs == 1
        y = top + (@node_height / 2.0) + (if two_way
                                            d.positive? ? -5 : 5
                                          else
                                            0
                                          end)
        x1 = d.positive? ? from[:x] + W : from[:x]
        x2 = d.positive? ? to[:x] : to[:x] + W
        k = d.positive? ? 5 : -5
        add(d.positive? ? :fwd : :back, ends, "M#{r x1},#{r y} L#{r x2 - k},#{r y}", x2, y,
            d.positive? ? 0 : Math::PI)
      elsif d.positive? && from[:row].zero?
        x1 = cx(edge[:from]) + 14
        x2 = cx(edge[:to]) - 14
        h = arc_height(d)
        add(:fwd, ends, "M#{r x1},#{r top} C#{r x1},#{r top - h} #{r x2},#{r top - h} " \
                        "#{r x2},#{r top - 5}", x2, top, Math::PI / 2)
      else
        yb = top + @node_height
        h = arc_height(d.abs)
        s = d.positive? ? 1 : -1
        x1 = cx(edge[:from]) + (14 * s)
        x2 = cx(edge[:to]) - (14 * s)
        add(d.positive? ? :fwd : :back, ends, "M#{r x1},#{r yb} C#{r x1},#{r yb + h} " \
                                              "#{r x2},#{r yb + h} #{r x2},#{r yb + 5}",
            x2, yb, -Math::PI / 2)
      end
    end

    # Free movement: Pause leaves any In progress status for a Waiting one, and Resume goes back.
    def draw_bracket
      xs = @started.map { cx(it.id) }
      bx1 = xs.min
      bx2 = xs.max
      if bx2 - bx1 < 40
        centre = (bx1 + bx2) / 2.0
        bx1 = centre - 20
        bx2 = centre + 20
      end
      by = @spine_bottom + 16
      dy = (@y1 - by) / 2.0
      started_ids = @started.map(&:id)
      stems = xs.map { "M#{r it},#{r @y0 + @node_height} L#{r it},#{r by}" }.join(' ')
      add(:pause, started_ids + @waits.map(&:id), "#{stems} M#{r bx1},#{r by} L#{r bx2},#{r by}")

      @waits.each_with_index do |wait, j|
        wl = cx(wait.id) - 14
        wr = cx(wait.id) + 14
        px = wl.clamp(bx1, bx2)
        rx = wr.clamp(bx1, bx2)
        if rx - px < 20
          centre = ((px + rx) / 2.0).clamp(bx1 + 10, bx2 - 10)
          px = centre - 10
          rx = centre + 10
        end
        ends = started_ids + [wait.id]
        pause = Label.new(x: [px, wl].min - 6, y: by + dy + 4, text: :pause, anchor: 'end')
        resume = Label.new(x: [rx, wr].max + 6, y: by + dy + 4, text: :resume, anchor: 'start')
        add(:pause, ends, "M#{r px},#{r by} C#{r px},#{r by + dy} #{r wl},#{r @y1 - dy} " \
                          "#{r wl},#{r @y1 - 5}", wl, @y1, Math::PI / 2, j.zero? ? pause : nil)
        add(:pause, ends, "M#{r wr},#{r @y1} C#{r wr},#{r @y1 - dy} #{r rx},#{r by + dy} " \
                          "#{r rx},#{r by + 5}", rx, by, -Math::PI / 2,
            j == @waits.size - 1 ? resume : nil)
      end
    end

    # Where cards start, and where they finish.
    def draw_terminals
      if (first = @spine.first)
        sy = @y0 + (@node_height / 2.0)
        sx = PAD + 12
        x = @pos.fetch(first.id)[:x]
        add(:fwd, [first.id], "M#{r sx + 8},#{r sy} L#{r x - 5},#{r sy}", x, sy, 0)
        @terminals << Terminal.new(kind: :start, x: sx, y: sy, ends: [first.id])
      end
      return if @finish.nil?

      ex = @pos.fetch(@finish.id)[:x] + W + 40
      ey = @y0 + (@node_height / 2.0)
      add(:fwd, [@finish.id], "M#{r ex - 40},#{r ey} L#{r ex - 14},#{r ey}", ex - 9, ey, 0)
      @terminals << Terminal.new(kind: :finish, x: ex, y: ey, ends: [@finish.id])
    end

    def stage_boxes
      runs = @spine.chunk_while { |a, b| a.stage_id == b.stage_id }.select { it.first.stage_id }
      runs.map do |run|
        x1 = @pos.fetch(run.first.id)[:x] - 10
        x2 = @pos.fetch(run.last.id)[:x] + W + 10
        Box.new(stage: run.first.stage, x: x1, y: @y0 - STAGE_HEAD, width: x2 - x1,
                height: @node_height + STAGE_HEAD + 10)
      end
    end

    def add(kind, ends, path, tip_x = nil, tip_y = nil, angle = nil, label = nil)
      head = tip_x && arrow_head(tip_x, tip_y, angle)
      @edges << Edge.new(kind:, ends:, path:, head:, label:)
    end

    def arrow_head(tip_x, tip_y, angle)
      length = 7
      half = 3.6
      ux = Math.cos(angle)
      uy = Math.sin(angle)
      base_x = tip_x - (length * ux)
      base_y = tip_y - (length * uy)
      "M#{r tip_x},#{r tip_y} L#{r base_x - (half * uy)},#{r base_y + (half * ux)} " \
        "L#{r base_x + (half * uy)},#{r base_y - (half * ux)} Z"
    end

    # One decimal place, and no trailing ".0", so paths stay short.
    def r(value)
      rounded = value.round(1)
      rounded == rounded.to_i ? rounded.to_i.to_s : rounded.to_s
    end
end
