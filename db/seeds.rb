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
# card can be identified afterwards, roughly a tenth of the cards are closed (with an outcome of
# their workflow and a real `closed_by`), one column is deliberately pushed past
# CardsController::PER_COLUMN_LIMIT so the board's "+N more" branch actually runs, and
# `board_position` is numbered 1..n per column at the end so board reorders start from a real
# order rather than an all-zeros tie.

# Seeded RNG keeps the generated spread reproducible across runs and machines.
rng = Random.new(20_240_527)

# --- Templates ------------------------------------------------------------------------------------

# Codaset's template workflows, level with their definitions in Workflow::Template, before anything
# links to them. Every deploy runs the same sync (`bin/rails workflows:sync_templates`).
Workflow::Template.sync!

# --- People ---------------------------------------------------------------------------------------

# Who to sign in as. Auth is passwordless, so any of these gets you in: enter the address at
# /session/new and read the magic link or the 6-digit code at /letter_thief.
#
#   margaret.hamilton@codaset.app  Start here. Two orgs, six projects, a heavy assigned queue and
#                                  a healthy spread of closed and triage cards — and she is an
#                                  ordinary member of both, so nothing is coloured by ownership.
#                                  She is also a member of Workroom, the real issues below.
#   joel.moss@codaset.app          Filed nearly every Workroom issue (db/seeds/workroom.rb): the
#                                  seat for real data rather than generated data.
#   grace.hopper@codaset.app       The most assigned work of anyone. Reach for her when the thing
#                                  under test is an assignee-driven surface.
#   ada.lovelace@codaset.app       Same reach as Margaret, but she CREATED Acme Corp — the seat to
#                                  use when ownership is the thing being tested, and to avoid when
#                                  it isn't.
#   linus.torvalds@codaset.app     One org, three projects, no overlap. The narrow account: does a
#                                  small dataset still render sensibly.
#
# The crowded column (see 'One crowded column' below) lives on Acme Corp's first project, so only
# its members — the first four handles plus margaret.hamilton — can see the board that exercises
# `PER_COLUMN_LIMIT`. Sign in as anyone else and that branch never renders.
people = %w[
  ada.lovelace grace.hopper alan.turing katherine.johnson linus.torvalds
  margaret.hamilton dennis.ritchie barbara.liskov ken.thompson radia.perlman
].map { |handle| User.find_or_create_by!(email_address: "#{handle}@codaset.app") }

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

# Every organisation is created with a Team kanban workflow (see Organisation), and a project uses
# its organisation's unless told otherwise. Acme Corp also gets a Staged delivery workflow for its
# first, busiest project, so the board has a Triage status, stages and a Waiting status to show.
staged = Workflow.find_by(organisation: organisations[0], name: 'Staged delivery') ||
         Workflow.create_from_template!(:staged_delivery, organisation: organisations[0])

project_names = {
  organisations[0] => ['Website Relaunch', 'Mobile App', 'Billing Platform'],
  organisations[1] => ['Data Pipeline', 'Internal Tools'],
  organisations[2] => ['API v2', 'Onboarding Flow', 'Analytics Dashboard']
}
projects_by_org = project_names.each_with_object({}) do |(org, names), acc|
  acc[org] = names.map { |name| Project.find_or_create_by!(name:, organisation: org) }
end
# A project uses one or more workflows (ADR 0004). Website Relaunch switches to Staged delivery, and
# Billing Platform uses two — Bug triage, its default, and Delivery, which Mobile App also uses —
# so the board switcher, the organisation-wide board and the Overview all have something to show.
def seed_workflow(organisation, name, statuses)
  Workflow.find_by(organisation:, name:) || Workflow.create!(organisation:, name:).tap do |workflow|
    statuses.each_with_index do |(status, category), index|
      workflow.statuses.create!(name: status, category:, position: index + 1,
                                colour: Status::DEFAULT_COLOURS.fetch(category))
    end
    workflow.outcomes.create!(name: 'Done', success: true, position: 1)
    workflow.outcomes.create!(name: "Won't do", success: false, position: 2)
  end
end

def use_workflows(project, default, *others)
  [default, *others].each { ProjectWorkflow.find_or_create_by!(project:, workflow: it) }
  project.update!(default_workflow: default)
  project.project_workflows.where.not(workflow: [default, *others]).delete_all
end

bug_triage = seed_workflow(organisations[0], 'Bug triage',
                           [['New', :triage], ['Confirmed', :not_started], ['Fixing', :in_progress],
                            ['Waiting on reporter', :waiting], ['Fixed', :done]])
delivery = seed_workflow(organisations[0], 'Delivery',
                         [['Backlog', :not_started], ['Building', :in_progress],
                          ['Shipped', :done]])

website, mobile, billing = projects_by_org.fetch(organisations[0])
use_workflows(website, staged)
use_workflows(billing, bug_triage, delivery)
use_workflows(mobile, mobile.default_workflow, delivery)

# Sharing (ADR 0004): Acme Corp shares Bug triage with its members' organisations, Grace (in both)
# links it into Globex, and Acme then renames a status — so Globex has an update waiting, with a
# preview of where Data Pipeline's cards will be, and both workflow lists show the link.
if !Workflow.exists?(organisation: organisations[1], source: bug_triage)
  Workflows::SetSharing.call(workflow: bug_triage, actor: people[0], sharing: 'organisations')
  linked = Workflows::LinkCopy.call(workflow: bug_triage, organisation: organisations[1],
                                    actor: people[1]).value
  data_pipeline = projects_by_org.fetch(organisations[1]).first
  use_workflows(data_pipeline, linked, data_pipeline.default_workflow)
  Workflows::RenameStatus.call(workflow: bug_triage, actor: people[0],
                               status_id: bug_triage.statuses.find_by!(name: 'Confirmed').id,
                               name: 'Accepted')
end

# --- Personal organisations -----------------------------------------------------------------------

# Every user owns one, created with them — see User. It is where a card goes when it belongs to
# nobody but its author, and it takes projects, workflows and a board like any other organisation,
# which is the point: give each person one project here so that board is not empty in QA. What it
# cannot do is be renamed or deleted, so there is no cog beside it in the org switcher.
personal_projects = people.to_h do |person|
  [person.id, Project.find_or_create_by!(name: 'Notes', organisation: person.personal_organisation)]
end

# --- Cards ----------------------------------------------------------------------------------------

card_target = 420

# The board is per (project, status), so a uniform spread leaves every column with a card or two
# and nothing to test against. Most cards land in one of two projects, and everything else shares
# the remainder — enough to keep the other boards non-empty without flattening the busy one.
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
    'Slack notifications on status change', 'Markdown support in descriptions',
    'Card templates per project', 'Keyboard shortcuts for triage',
    'Inline editing of card titles', 'Per-org custom workflow statuses',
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

# Weighted by category so the board looks lived-in, whatever each workflow calls its statuses.
# A card whose workflow has no status in the drawn category stays where it started.
category_pool = [
  *([:triage] * 16), *([:not_started] * 30), *([:in_progress] * 20), *([:waiting] * 4),
  *([:done] * 19)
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

# Counted without the Workroom organisation's cards (see below), which are real issues rather than
# part of this spread, so a few deleted synthetic cards are still topped up.
needed = card_target - Card.where.not(organisation: Organisation.where(name: 'Workroom')).count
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
    # Spread over the workflows a project uses, so each of its boards has cards.
    starting_workflow_id: project && project.workflows.to_a.sample(random: rng).id,
    assignee: rng.rand < 0.78 ? members.sample(random: rng) : nil,
    description: rng.rand < 0.55 ? descriptions.sample(random: rng) : nil
  )

  # Backdate so the "Created" column and newest-first ordering have a realistic spread. This skips
  # validations/callbacks deliberately, and transition_to! never touches created_at.
  stamp = rng.rand(0..90).days.ago - rng.rand(0..86_399).seconds
  card.update_columns(created_at: stamp, updated_at: stamp) # rubocop:disable Rails/SkipsModelValidations

  workflow = card.workflow
  category = category_pool.sample(random: rng)
  status = workflow.statuses.active.where(category:).to_a.sample(random: rng)
  if status && status != card.status
    metadata = { actor_id: creator.id, source: 'seed' }
    # A seeded pause goes through an In progress status first, which is what a real one looks like
    # in the history, and what lets Resume find somewhere to return to.
    working = workflow.statuses.active.in_progress.to_a.sample(random: rng)
    card.transition_to!(working.id, metadata:) if status.waiting? && working
    card.transition_to!(status.id, metadata:)
  end

  # Closure is orthogonal to position, so a closed card keeps the status it had — and it closes
  # LAST, because `closed_card_cannot_move` refuses a move on an already-closed card. `closed_by`
  # is set explicitly, to a member, the way Card::Close sets it from its actor — and
  # the show page renders "Closed as … by …" from it.
  next if rng.rand >= 0.12
  # A status that closes the cards arriving in it already closed this one, and recorded it.
  next if card.closed?

  card.update!(closed_at: [stamp + rng.rand(1..14).days, Time.current].min,
               outcome: workflow.outcomes.active.to_a.sample(random: rng),
               closed_by: members.sample(random: rng))
  # Its history says so too, as Card::Close's would. Stamped now, like the moves above it, so the
  # timeline reads it after them.
  card.events.create!(action: 'close', actor: card.closed_by,
                      details: { outcome_id: card.outcome&.id, outcome_name: card.outcome&.name })
end

# --- One crowded column ---------------------------------------------------------------------------

# `CardsController::PER_COLUMN_LIMIT` caps a board column at 50 and shows a total beyond it. No
# random spread ever reaches that — 420 cards over a dozen projects and their statuses is a card or
# two per column — so one column is filled deliberately. Topped up rather than appended, so a
# re-run leaves it at the same size.
crowded_project = busy_projects.first
crowded_status  = crowded_project.default_workflow.statuses.active.in_board_order
                                 .find_by!(category: :not_started)
crowded_members = members_by_org.fetch(crowded_project.organisation)
crowded_scope   = Card.where(project_id: crowded_project.id, closed_at: nil)
                      .at_status(crowded_status)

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
    description: descriptions.sample(random: rng),
    state: crowded_status.id
  )
  stamp = rng.rand(0..60).days.ago - rng.rand(0..86_399).seconds
  card.update_columns(created_at: stamp, updated_at: stamp) # rubocop:disable Rails/SkipsModelValidations
end

# --- Content that stresses the layout -------------------------------------------------------------

# Real data is not all short. These sit in the crowded column so they are one click from the board,
# and they are found by title rather than topped up by count — `strip_attributes` collapses runs of
# whitespace on save, so the stress is length, not padding.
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

  Card.create!(title:, type:, creator: crowded_members.first, description:,
               organisation: crowded_project.organisation, project: crowded_project,
               assignee: crowded_members.last, state: crowded_status.id)
end

# --- Roles, restricted workflows and admins -------------------------------------------------------

# Everything above runs on free movement with nobody holding a role, so entry rules, restricted
# moves and the read-only editor would have nothing to show. Initech gets the Editorial and Approval
# gate templates, each as a linked copy on a project of its own, with someone holding the role each
# gate needs — sign in as them to pass it, as anyone else in Initech to be refused:
#
#   ben.okafor@codaset.app    Legal in Initech's Editorial: the only one who can schedule a story.
#   priya.shah@codaset.app    Approver in Initech's Approval gate: the only one who can approve.
#
# Acme Corp gets a second admin (alan.turing), and Globex lets every member manage its workflows,
# so the editor is open to all there and read-only to ordinary members everywhere else.
def seed!(result)
  raise "Seeding failed: #{result.message}" if result.refused?

  result.value
end

initech = organisations[2]
initech_admin = initech.creator
ben, priya = %w[ben.okafor priya.shah].map do |handle|
  User.find_or_create_by!(email_address: "#{handle}@codaset.app").tap do |user|
    OrganisationMembership.find_or_create_by!(user:, organisation: initech)
  end
end

[[:editorial, 'Spring issue', 'Legal', ben,
  [['Night markets of Taipei', 'Pitches'], ['A year without plastic', 'Pitches'],
   ['The last lighthouse keepers', 'Drafting'], ['Rewilding the Thames', 'Drafting'],
   ['Interview with a type designer', 'Editing'],
   ['Inside the supplement industry', 'Legal review'],
   ['Spring recipes from Lisbon', 'Scheduled']]],
 [:approval, 'Equipment requests', 'Approver', priya,
  [['16-inch laptop', 'Requested'], ['Noise-cancelling headphones', 'Requested'],
   ['Standing desk', 'Awaiting approval'], ['Conference room camera', 'Awaiting approval'],
   ['Monitor arms ×4', 'Approved'], ['Replacement keyboard', 'Ordered']]]]
  .each do |(template_key, project_name, role_name, holder, cards)|
  template = Workflow::Template.fetch(template_key).workflow
  copy = Workflow.find_by(organisation: initech, source: template) ||
         seed!(Workflows::LinkCopy.call(workflow: template, organisation: initech, actor: nil))
  project = Project.find_or_create_by!(name: project_name, organisation: initech)
  use_workflows(project, copy)

  seed!(Workflows::SetRoleHolder.call(workflow: copy, actor: initech_admin,
                                      role_id: copy.roles.find_by!(name: role_name).id,
                                      user_id: holder.id, held: true))

  members = members_by_org.fetch(initech) + [ben, priya]
  cards.each do |(title, status_name)|
    next if Card.exists?(title:)

    Card.create!(title:, type: :chore, creator: members.sample(random: rng),
                 organisation: initech, project:, assignee: members.sample(random: rng),
                 state: copy.statuses.active.find_by!(name: status_name).id)
  end
end

acme, globex = organisations
seed!(Organisations::SetAdmin.call(organisation: acme, actor: acme.creator, user_id: people[2].id,
                                   admin: true))
seed!(Organisations::SetMembersManageWorkflows.call(organisation: globex, actor: globex.creator,
                                                    enabled: true))

# --- Real issues ----------------------------------------------------------------------------------

# Every issue of github.com/joelmoss/workroom, from a local snapshot that is not in git. See the
# file for how the labels map onto its workflow and how to fetch the snapshot. Without one (CI, a
# fresh clone) this is skipped. Before the board order below, so its open cards are numbered with
# everyone else's.
load Rails.root.join('db/seeds/workroom.rb')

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
