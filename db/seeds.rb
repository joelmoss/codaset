# frozen_string_literal: true

# This file should ensure the existence of records required to run the application in every
# environment (production, development, test). The code here should be idempotent so that it can be
# executed at any point in every environment. The data can then be loaded with the bin/rails db:seed
# command (or created alongside the database with db:setup).
#
# Structural records (users, organisations, memberships, projects) are created with
# find_or_create_by!, so re-running is safe. Cards are topped up to CARD_TARGET, so the bulk data
# settles at a fixed size rather than growing on every run. Use `bin/rails db:seed:replant` to wipe
# and regenerate from scratch.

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

# --- Cards ----------------------------------------------------------------------------------------

card_target = 140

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

needed = card_target - Card.count
needed = 0 if needed.negative?

needed.times do
  org     = organisations.sample(random: rng)
  members = members_by_org.fetch(org)
  creator = members.sample(random: rng)
  type    = titles.keys.sample(random: rng)

  org_projects = projects_by_org.fetch(org)
  project = rng.rand < 0.7 ? org_projects.sample(random: rng) : nil

  # ~15% of cards float free of an org so the home dashboard's "Org" column has something to show;
  # an org-less card can't carry a project.
  if rng.rand < 0.15
    org = nil
    project = nil
  end

  card = Card.create!(
    title: titles.fetch(type).sample(random: rng),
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
  next if position == 'triage'

  pipeline_name, lane = position
  pipeline = Pipeline.active.for_project(card.project_id).find_by(name: pipeline_name)
  next if pipeline.nil?

  metadata = { actor_id: creator.id, source: 'seed' }
  # `paused` is reachable only from `doing`, so a seeded pause goes through it — which is also what
  # a real one looks like in the history.
  card.transition_to!('doing', pipeline_id: pipeline.id, metadata:) if lane == 'paused'
  card.transition_to!(lane, pipeline_id: pipeline.id, metadata:)
end
