# frozen_string_literal: true

# Two sets of seed data, both loaded by `bin/dev db:seed` unless SEEDS names one:
#
#   synthetic  db/seeds/synthetic.rb. Made up, and shaped for QA: edge cases, a crowded column,
#              roles and shared workflows. It ends with db/seeds/stories.rb, a few pieces of work
#              written out in full, with comments, children and blockers. Always there, so CI and a
#              fresh clone seed this.
#   real       db/seeds/real/*.json. Tickets exported from real projects, one file per source,
#              through Seeds::Source. The files are gitignored; a source without one is skipped.
#              `bin/dev seeds:export` fetches them from the sources in db/seeds/sources.yml.
#
#   SEEDS=synthetic bin/dev db:seed     only the made-up set
#   SEEDS=real bin/dev db:seed          only the real set
#
# Both are idempotent, so re-running is safe; `bin/dev db:seed:replant` wipes and starts over.

sets = ENV.fetch('SEEDS', 'all')
if %w[all synthetic real].exclude?(sets)
  raise ArgumentError, "SEEDS must be synthetic, real or all, not #{sets.inspect}"
end

# Codaset's template workflows, level with their definitions in Workflow::Template, before anything
# links to them: every new organisation links a copy of one. Every deploy runs the same sync
# (`bin/rails workflows:sync_templates`).
Workflow::Template.sync!

load Rails.root.join('db/seeds/synthetic.rb') if sets != 'real'
Seeds::Source.load_all if sets != 'synthetic'

# --- Board order ----------------------------------------------------------------------------------

# Every card above lands with `board_position` at its default of 0, so `in_board_order` falls back
# to created_at for all of them and a drag has no existing order to slot into. Number each board
# column 1..n instead, matching what `Card::Move` maintains: one order per status, shared by every
# board that shows it (open cards only), so a seeded board and a dragged one are indistinguishable.
Status.find_each do |status|
  Card.where(closed_at: nil).at_status(status).in_board_order.each_with_index do |card, index|
    next if card.board_position == index + 1

    card.update_columns(board_position: index + 1) # rubocop:disable Rails/SkipsModelValidations
  end
end
