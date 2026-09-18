# frozen_string_literal: true

# This file should ensure the existence of records required to run the application in every
# environment (production, development, test). The code here should be idempotent so that it can be
# executed at any point in every environment. The data can then be loaded with the bin/rails db:seed
# command (or created alongside the database with db:setup).
#
# Structural records (users, organisations, memberships, projects) are created with
# find_or_create_by!, so re-running is safe. Cards are topped up to a target, so the bulk data
# settles at a fixed size rather than growing on every run. Use `bin/rails db:seed:replant` to wipe
# and regenerate from scratch.
#
# The shape here is chosen for QA rather than for realism alone: every title is unique so a dragged
# card can be identified afterwards, roughly a tenth of the cards are closed (with all three
# reasons and a real `closed_by`), one column is deliberately pushed past
# CardsController::PER_COLUMN_LIMIT so the board's "+N more" branch actually runs, and
# `board_position` is numbered 1..n per column at the end so board reorders start from a real
# order rather than an all-zeros tie.

# Seeded RNG keeps the generated spread reproducible across runs and machines.
rng = Random.new(20_240_527)

# --- System pipelines -----------------------------------------------------------------------------

# The built-in workflow sequence, shared by every card with no project of its own, and the template
# every new project copies. Mirrored in test/fixtures/pipelines.yml, because `db:test:prepare`
# loads the schema and never runs this file.
Pipeline::DEFAULT_NAMES.each_with_index do |name, index|
  Pipeline.system.find_or_create_by!(name:) { it.position = index + 1 }
end

# --- People ---------------------------------------------------------------------------------------

# Who to sign in as. Auth is passwordless, so any of these gets you in: enter the address at
# /session/new and read the magic link or the 6-digit code at /letter_thief.
#
#   margaret.hamilton@codaset.dev  Start here. Two orgs, six projects, a heavy assigned queue and
#                                  a healthy spread of closed and triage cards — and she is an
#                                  ordinary member of both, so nothing is coloured by ownership.
#   grace.hopper@codaset.dev       The most assigned work of anyone. Reach for her when the thing
#                                  under test is an assignee-driven surface.
#   ada.lovelace@codaset.dev       Same reach as Margaret, but she CREATED Acme Corp — the seat to
#                                  use when ownership is the thing being tested, and to avoid when
#                                  it isn't.
#   linus.torvalds@codaset.dev     One org, three projects, no overlap. The narrow account: does a
#                                  small dataset still render sensibly.
#
# The crowded column (see 'One crowded column' below) lives on Acme Corp's first project, so only
# its members — the first four handles plus margaret.hamilton — can see the board that exercises
# `PER_COLUMN_LIMIT`. Sign in as anyone else and that branch never renders.
people = %w[
  ada.lovelace grace.hopper alan.turing katherine.johnson linus.torvalds
  margaret.hamilton dennis.ritchie barbara.liskov ken.thompson radia.perlman
].map { |handle| User.find_or_create_by!(email_address: "#{handle}@codaset.dev") }

# --- Organisations --------------------------------------------------------------------------------

org_specs = [
  { name: 'Acme Corp', creator: people[0] },
  { name: 'Globex',    creator: people[1] },
  { name: 'Initech',   creator: people[4] }
]
organisations = org_specs.map do |spec|
  Organisation.find_or_create_by!(name: spec[:name]) { it.creator = spec[:creator] }
end

# --- Memberships ----------------------------------------------------------------------------------
# Each org gets a distinct cast, with some people spanning multiple orgs.

members_by_org = {
  organisations[0] => people.values_at(0, 1, 2, 3, 5),
  organisations[1] => people.values_at(1, 2, 6, 7),
  organisations[2] => people.values_at(4, 5, 8, 9, 0)
}
members_by_org.each do |org, members|
  members.each { |user| OrganisationMembership.find_or_create_by!(user:, organisation: org) }
end

# --- Projects -------------------------------------------------------------------------------------

project_names = {
  organisations[0] => ['Website Relaunch', 'Mobile App', 'Billing Platform'],
  organisations[1] => ['Data Pipeline', 'Internal Tools'],
  organisations[2] => ['API v2', 'Onboarding Flow', 'Analytics Dashboard']
}
projects_by_org = project_names.each_with_object({}) do |(org, names), acc|
  acc[org] = names.map { |name| Project.find_or_create_by!(name:, organisation: org) }
end

# --- Personal organisations -----------------------------------------------------------------------

# Every user owns one, created with them — see User. It is where a card goes when it belongs to
# nobody but its author, and it takes projects, pipelines and a board like any other organisation,
# which is the point: give each person one project here so that board is not empty in QA. What it
# cannot do is be renamed or deleted, so there is no cog beside it in the org switcher.
personal_projects = people.to_h do |person|
  [person.id, Project.find_or_create_by!(name: 'Notes', organisation: person.personal_organisation)]
end

# --- Cards ----------------------------------------------------------------------------------------

card_target = 420

# The board is per (project, pipeline, lane), so a uniform spread leaves every column with a card
# or two and nothing to test against. Most cards land in one of two projects, and everything else
# shares the remainder — enough to keep the other boards non-empty without flattening the busy one.
busy_projects = [projects_by_org.fetch(organisations[0]).first,
                 projects_by_org.fetch(organisations[2]).first]

titles = {
  bug: [
    'Login redirect loops on expired session', 'Card drag drops into the wrong column',
    'Avatar upload fails for PNGs over 2MB', 'Timezone offset wrong in activity feed',
    'Search returns archived projects', 'Duplicate emails sent on retry',
    'Kanban badge count off by one', 'CSV export truncates long descriptions',
    'OTP email lands in spam', 'Project filter resets on back navigation',
    'Webhook retries hammer the endpoint', 'Mobile nav overlaps the header'
  ],
  feature: [
    'Add bulk card assignment', 'Saved filters for the board',
    'Slack notifications on state change', 'Markdown support in descriptions',
    'Card templates per project', 'Keyboard shortcuts for triage',
    'Inline editing of card titles', 'Per-org custom workflow lanes',
    'Card comments and mentions', 'Calendar view for due dates',
    'Public read-only board links', 'Email digest of assigned work'
  ],
  chore: [
    'Upgrade to Rails 8.1', 'Backfill organisation_id on legacy cards',
    'Add request-id logging', 'Tidy up unused CSS modules',
    'Document the Stateful concern', 'Bump Sidekiq and Redis client',
    'Add database indexes for the board query', 'Rotate API signing keys',
    'Prune stale sessions job', 'Migrate fixtures to fixture_kit',
    'Audit N+1s on the dashboard', 'Refresh the seed data'
  ]
}

descriptions = [
  'Reported by a customer; needs a repro before we estimate.',
  'Blocks the next release — prioritise once design signs off.',
  'Low priority, picked up when there is slack in the sprint.',
  'Spike first: unclear whether this is a one-line fix or a rabbit hole.',
  'Has a workaround documented in the runbook.',
  'Touches the billing path, so pair with someone who knows it.',
  'Waiting on the API v2 work to land before this can start.'
]

# Weighted lane pools so the board looks lived-in. A position is a pipeline plus a lane, and card
# type no longer picks the pipeline — every card in a project can enter any of its pipelines — so
# one pool serves every type. 'triage' entries become cards with no transition recorded at all.
position_pool = [
  *(['triage'] * 16),
  *([%w[plan todo]] * 8), *([%w[plan doing]] * 5), *([%w[plan paused]] * 2),
  *([%w[plan done]] * 4),
  *([%w[dev todo]] * 12), *([%w[dev doing]] * 9), *([%w[dev paused]] * 2), *([%w[dev done]] * 6),
  *([%w[qa todo]] * 6), *([%w[qa doing]] * 4), *([%w[qa done]] * 4),
  *([['deploy:staging', 'todo']] * 3), *([['deploy:staging', 'doing']] * 2),
  *([['deploy:staging', 'done']] * 2),
  *([['deploy:production', 'todo']] * 2), *([['deploy:production', 'doing']] * 1),
  *([['deploy:production', 'done']] * 3)
]

# Titles repeat across hundreds of cards, and a board test that cannot name the card it just
# dragged is not a test. The counter runs across every card in the file, including the ones the
# blocks below add, so no two cards ever read the same. It resumes from the highest suffix already
# in the table rather than from zero: delete a few cards and re-seed, and the top-up blocks below
# still run even though the main loop does not — starting at zero would reissue live titles.
sequence = Card.pluck(:title).filter_map { it[/#(\d+)\z/, 1]&.to_i }.max || 0
next_title = lambda { |type|
  sequence += 1
  "#{titles.fetch(type).sample(random: rng)} ##{sequence}"
}

needed = card_target - Card.count
needed = 0 if needed.negative?

needed.times do
  org     = organisations.sample(random: rng)
  members = members_by_org.fetch(org)
  creator = members.sample(random: rng)
  type    = titles.keys.sample(random: rng)

  org_projects = projects_by_org.fetch(org)
  # Half of the projected cards go to this org's busy project when it has one, so a couple of
  # boards are dense enough to scroll and paginate rather than every board holding two cards.
  busy = busy_projects.find { it.organisation_id == org.id }
  project = if busy && rng.rand < 0.5
              busy
            else
              rng.rand < 0.7 ? org_projects.sample(random: rng) : nil
            end

  # ~15% are personal: filed in the creator's own organisation rather than a shared one, which is
  # what a card nobody filed anywhere looks like now. A personal organisation has exactly one
  # member, so the only assignee it can offer is the creator.
  if rng.rand < 0.15
    org = creator.personal_organisation
    project = rng.rand < 0.6 ? personal_projects.fetch(creator.id) : nil
    members = [creator]
  end

  card = Card.create!(
    title: next_title.call(type),
    type:,
    creator:,
    organisation: org,
    project:,
    assignee: rng.rand < 0.78 ? members.sample(random: rng) : nil,
    description: rng.rand < 0.55 ? descriptions.sample(random: rng) : nil
  )

  # Backdate so the "Created" column and newest-first ordering have a realistic spread. This skips
  # validations/callbacks deliberately, and transition_to! never touches created_at.
  stamp = rng.rand(0..90).days.ago - rng.rand(0..86_399).seconds
  card.update_columns(created_at: stamp, updated_at: stamp) # rubocop:disable Rails/SkipsModelValidations

  # A position is (pipeline, lane), and the pipeline has to be one this card can actually reach —
  # its project's copy, or the system set when it has no project. 'triage' leaves the card with no
  # transition at all, which is what the initial state is for.
  position = position_pool.sample(random: rng)
  if position != 'triage'
    pipeline_name, lane = position
    pipeline = Pipeline.active.for_project(card.project_id).find_by(name: pipeline_name)

    if pipeline
      metadata = { actor_id: creator.id, source: 'seed' }
      # `paused` is reachable only from `doing`, so a seeded pause goes through it — which is also
      # what a real one looks like in the history.
      card.transition_to!('doing', pipeline_id: pipeline.id, metadata:) if lane == 'paused'
      card.transition_to!(lane, pipeline_id: pipeline.id, metadata:)
    end
  end

  # Closure is orthogonal to position, so a closed card keeps the pipeline and lane it had — and
  # it closes LAST, because `closed_card_cannot_move` refuses a move on an already-closed card.
  # `closed_by` is set explicitly: `close!` would default it to `Current.user`, which is nil in a
  # seed run, and the show page renders "Closed as … by …" from it.
  next if rng.rand >= 0.12

  card.update!(closed_at: [stamp + rng.rand(1..14).days, Time.current].min,
               closed_reason: Card.closed_reasons.keys.sample(random: rng),
               closed_by: members.sample(random: rng))
end

# --- One crowded column ---------------------------------------------------------------------------

# `CardsController::PER_COLUMN_LIMIT` caps a board column at 50 and shows a total beyond it. No
# random spread ever reaches that — 420 cards over eight projects, five pipelines and four lanes is
# a card or two per column — so one column is filled deliberately. Topped up rather than appended,
# so a re-run leaves it at the same size.
crowded_project  = busy_projects.first
crowded_pipeline = Pipeline.active.for_project(crowded_project.id).in_order.first
crowded_members  = members_by_org.fetch(crowded_project.organisation)
crowded_scope    = Card.joins(:transitions)
                       .where(project_id: crowded_project.id, closed_at: nil)
                       .where(transitions: { most_recent: true, to_state: 'todo',
                                             pipeline_id: crowded_pipeline.id })

(60 - crowded_scope.count).clamp(0, 60).times do
  type    = titles.keys.sample(random: rng)
  creator = crowded_members.sample(random: rng)
  card = Card.create!(
    title: next_title.call(type),
    type:,
    creator:,
    organisation: crowded_project.organisation,
    project: crowded_project,
    assignee: crowded_members.sample(random: rng),
    description: descriptions.sample(random: rng)
  )
  stamp = rng.rand(0..60).days.ago - rng.rand(0..86_399).seconds
  card.update_columns(created_at: stamp, updated_at: stamp) # rubocop:disable Rails/SkipsModelValidations
  card.transition_to!('todo', pipeline_id: crowded_pipeline.id,
                              metadata: { actor_id: creator.id, source: 'seed' })
end

# --- Content that stresses the layout -------------------------------------------------------------

# Real data is not all short. These sit in the crowded project's first column so they are one click
# from the board, and they are found by title rather than topped up by count — `strip_attributes`
# collapses runs of whitespace on save, so the stress is length, not padding.
[
  ['Investigate why the nightly reconciliation job occasionally reports a negative outstanding ' \
   'balance for organisations that closed a billing period mid-month', :bug,
   'Happens roughly once a fortnight and always for an organisation whose billing period closed ' \
   'between the job starting and the ledger snapshot being taken, which suggests the snapshot is ' \
   'read outside the transaction that closes the period. Reproducing it needs a fixture with two ' \
   'overlapping periods; the runbook workaround is to re-run the job, which settles it, but that ' \
   'hides the underlying race and we keep paying for it in support time.'],
  ['Short one', :chore, nil],
  ['Émoji, accents and “smart quotes” in a title — 日本語 too 🎯', :feature, 'Unicode in a title.']
].each do |(title, type, description)|
  next if Card.exists?(title:)

  creator = crowded_members.first
  card = Card.create!(title:, type:, creator:, description:,
                      organisation: crowded_project.organisation, project: crowded_project,
                      assignee: crowded_members.last)
  card.transition_to!('todo', pipeline_id: crowded_pipeline.id,
                              metadata: { actor_id: creator.id, source: 'seed' })
end

# --- Board order ----------------------------------------------------------------------------------

# Every card above lands with `board_position` at its default of 0, so `in_board_order` falls back
# to created_at for all of them and a drag has no existing order to slot into. Number each board
# column 1..n instead, matching what `Card#move_on_board` maintains: same group (pipeline + lane,
# open cards only), same order, so a seeded board and a dragged one are indistinguishable.
Pipeline.active.where.not(project_id: nil).pluck(:id).each do |pipeline_id|
  Card::BOARD_LANES.each do |lane|
    Card.joins(:transitions).where(closed_at: nil)
        .where(transitions: { most_recent: true, pipeline_id:, to_state: lane })
        .in_board_order.each_with_index do |card, index|
      next if card.board_position == index + 1

      card.update_columns(board_position: index + 1) # rubocop:disable Rails/SkipsModelValidations
    end
  end
end
