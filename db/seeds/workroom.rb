# frozen_string_literal: true

# Real issues, not generated ones: every issue of github.com/joelmoss/workroom, open and closed, as
# the cards of a Workroom organisation on a workflow built from the labels that repo triages with.
# The synthetic data in db/seeds.rb is shaped for QA edge cases; this is shaped by real use, so
# the titles, the descriptions, the spread across statuses and the ratio of closed to open are
# whatever the project actually produced.
#
# The issues come from a snapshot beside this file, so seeding never touches the network. The
# snapshot is gitignored: it is a megabyte of another project's issues, and they are not this
# repo's to carry. Without it this file does nothing, which is what CI and a fresh clone get.
# Fetch or refresh it with:
#
#   gh issue list -R joelmoss/workroom --state all --limit 2000 \
#     --json number,title,body,state,stateReason,labels,createdAt,closedAt,author,assignees \
#   | jq 'sort_by(.number) | map({number, title, state, state_reason: .stateReason,
#         labels: [.labels[].name], author: .author.login, assignees: [.assignees[].login],
#         created_at: .createdAt, closed_at: .closedAt, body})' > db/seeds/workroom_issues.json
#
# and re-run `bin/dev db:seed`: an issue already seeded is found by the source line its description
# ends with and left alone, so a refresh adds only the issues filed since. A changed title, label
# or state on an issue already seeded is not applied; `db:seed:replant` picks those up.
#
# Sign in as joel.moss@codaset.app, who filed nearly all of them, or as margaret.hamilton, who is a
# member so the "start here" account sees this organisation too.

snapshot = Rails.root.join('db/seeds/workroom_issues.json')
return if !snapshot.exist?

repo = 'joelmoss/workroom'
issues = JSON.parse(snapshot.read)

# GitHub login → seed handle (@codaset.app). Logins not listed keep their own name.
handles = { 'joelmoss' => 'joel.moss' }
authors = issues.flat_map { [it['author'], *it['assignees']] }.uniq.index_with do |login|
  User.find_or_create_by!(email_address: "#{handles.fetch(login, login)}@codaset.app")
end
owner = authors.fetch('joelmoss')

organisation = Organisation.find_or_create_by!(name: 'Workroom') { it.creator = owner }
[*authors.values, User.find_by!(email_address: 'margaret.hamilton@codaset.app')].each do |user|
  OrganisationMembership.find_or_create_by!(user:, organisation:)
end

# The workflow the repo's labels describe: an issue is filed for triage, may wait on more
# information, and is then made ready for a coding agent or for a person. Nothing on GitHub says an
# issue is being worked on, so In progress starts empty rather than guessed at. Built ad hoc rather
# than added to Workflow::Template::ALL, which would offer it in every organisation's gallery and
# sync it to production.
workflow = Workflow.find_by(organisation:, name: 'Workroom issues') ||
           Workflow::Template.new(
             key: :workroom_issues, name: 'Workroom issues', blurb: nil, stages: [],
             statuses: [{ name: 'Needs triage', category: :triage },
                        { name: 'Needs info', category: :waiting },
                        { name: 'Ready for agent', category: :not_started },
                        { name: 'Ready for human', category: :not_started, colour: 'teal' },
                        { name: 'In progress', category: :in_progress },
                        { name: 'Done', category: :done, closes: 'Done' }],
             outcomes: [['Done', true], ["Won't do", false], ['Duplicate', false]]
           ).create_for!(organisation:)

project = Project.find_or_create_by!(name: 'Workroom', organisation:)
ProjectWorkflow.find_or_create_by!(project:, workflow:)
project.update!(default_workflow: workflow)
project.project_workflows.where.not(workflow:).delete_all

statuses = workflow.statuses.active.index_by(&:name)
outcomes = workflow.outcomes.active.index_by(&:name)

# The status an issue's labels put it in, by precedence when it has more than one. An issue with
# none of them has not been triaged.
status_labels = { 'needs-info' => 'Needs info', 'needs-triage' => 'Needs triage',
                  'ready-for-human' => 'Ready for human', 'ready-for-agent' => 'Ready for agent' }
status_for = lambda { |labels|
  statuses.fetch(status_labels.find { |label, _| labels.include?(label) }&.last || 'Needs triage')
}

# Codaset has three card types; `flaky` is a kind of bug and `idea` a kind of feature. Anything
# else (documentation, or no type label at all) is a chore. Labels with no home in Codaset
# (`remote`, `flaky`, `idea`, `wontfix`) are otherwise dropped.
type_for = lambda { |labels|
  if labels.intersect?(%w[bug flaky]) then :bug
  elsif labels.intersect?(%w[enhancement idea]) then :feature
  else :chore
  end
}

# Closed as completed lands in Done, which closes it as Done; closed as not planned or duplicate
# stays where triage left it, closed with the matching outcome.
outcome_for = { 'NOT_PLANNED' => "Won't do", 'DUPLICATE' => 'Duplicate' }

source_line = ->(number) { "Imported from https://github.com/#{repo}/issues/#{number}" }
seeded = project.cards.pluck(:description)
                .filter_map { it&.[](%r{/issues/(\d+)\z}, 1)&.to_i }.to_set

# Every stamp is the issue's own, so a card's age, its history and the order of its moves read as
# they happened on GitHub. These write with update_columns deliberately: none of the callbacks
# that a create or a move runs should run again for a date.
# rubocop:disable-next Rails/SkipsModelValidations
issues.each do |issue|
  next if seeded.include?(issue['number'])

  labels     = issue['labels']
  creator    = authors.fetch(issue['author'])
  created_at = Time.zone.parse(issue['created_at'])
  closed_at  = issue['closed_at'] && Time.zone.parse(issue['closed_at'])
  start      = status_for.call(labels)

  card = Card.create!(
    title: issue['title'], type: type_for.call(labels), creator:, organisation:, project:,
    assignee: issue['assignees'].first&.then { authors.fetch(it) },
    description: [issue['body'].presence, source_line.call(issue['number'])].compact.join("\n\n"),
    state: start.id
  )
  card.update_columns(created_at:, updated_at: created_at)
  card.transitions.update_all(created_at:, updated_at: created_at)

  next if closed_at.nil?

  if issue['state_reason'] == 'COMPLETED'
    card.transition_to!(statuses.fetch('Done').id, metadata: { actor_id: owner.id, source: 'seed' })
    card.transitions.where(most_recent: true)
        .update_all(created_at: closed_at, updated_at: closed_at)
  else
    card.update!(closed_at:, closed_by: owner,
                 outcome: outcomes.fetch(outcome_for.fetch(issue['state_reason'], "Won't do")))
    card.record_event!('close', actor_id: owner.id)
  end
  # Last, because closing saves through callbacks and stamps both with now.
  card.update_columns(closed_at:, updated_at: closed_at)
  card.events.update_all(created_at: closed_at)
end
