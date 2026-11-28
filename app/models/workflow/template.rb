# frozen_string_literal: true

# The built-in workflow definitions, taken from the nine the prototype on the
# `prototype/customisable-workflows` branch tested the model against. Until the gallery exists
# (slice 7), Codaset seeds new organisations: Simple to-do for a personal organisation and Team
# kanban for any other. The development seeds and the editor's flow diagram use the rest.
#
# Plain data rather than rows. The prototype's card limits, entry rules and restricted movement are
# left out on purpose: they arrive with their own schema, and a definition that named them would
# promise behaviour nothing delivers yet.
#
# A status is a hash: `name` and `category`, and optionally `colour` (the category's default when
# absent), `stage` (by name) and `closes` (the name of the outcome that closes arriving cards).
# Board order is the order listed. The last Done status is final, as in the prototype. Outcomes are
# `[name, success]`.
Workflow::Template = Data.define(:key, :name, :blurb, :stages, :statuses, :outcomes) do
  def self.fetch(key) = Workflow::Template::ALL.fetch(key)

  def create_for!(organisation:, organisation_default: false)
    Workflow.transaction do
      workflow = Workflow.create!(organisation:, name:, organisation_default:)
      stages_by_name = stages.each_with_index.to_h do |stage, index|
        [stage, workflow.stages.create!(name: stage, position: index + 1)]
      end
      outcomes_by_name = outcomes.each_with_index.to_h do |(outcome, success), index|
        [outcome, workflow.outcomes.create!(name: outcome, success:, position: index + 1)]
      end
      final = statuses.rindex { it[:category] == :done }
      statuses.each_with_index do |status, index|
        category = status.fetch(:category)
        workflow.statuses.create!(
          name: status.fetch(:name), category:, position: index + 1, final: index == final,
          colour: status[:colour] || Status::DEFAULT_COLOURS.fetch(category),
          stage: stages_by_name[status[:stage]],
          closes_with_outcome: status[:closes] && outcomes_by_name.fetch(status[:closes])
        )
      end
      workflow
    end
  end
end

Workflow::Template::ALL = [
  Workflow::Template.new(
    key: :simple_todo, name: 'Simple to-do', stages: [],
    blurb: 'Two statuses. Moving a card to Done closes it.',
    statuses: [{ name: 'To do', category: :not_started },
               { name: 'Done', category: :done, closes: 'Done' }],
    outcomes: [['Done', true], ['Dropped', false]]
  ),
  Workflow::Template.new(
    key: :team_kanban, name: 'Team kanban', stages: [],
    blurb: 'Pull work across a board, from backlog to done.',
    statuses: [{ name: 'Backlog', category: :not_started, colour: 'grey' },
               { name: 'Ready', category: :not_started },
               { name: 'In progress', category: :in_progress },
               { name: 'Review', category: :in_progress, colour: 'teal' },
               { name: 'Done', category: :done }],
    outcomes: [['Shipped', true], ["Won't do", false], ['Duplicate', false]]
  ),
  Workflow::Template.new(
    key: :staged_delivery, name: 'Staged delivery', stages: %w[Plan Build QA Release],
    blurb: 'Stages, each with To do, Doing and Done.',
    statuses: [
      { name: 'Triage', category: :triage },
      *%w[Plan Build QA Release].flat_map do |stage|
        [{ name: 'To do', category: :not_started, stage: },
         { name: 'Doing', category: :in_progress, stage: },
         { name: 'Done', category: :done, stage: }]
      end,
      { name: 'On hold', category: :waiting, colour: 'slate' }
    ],
    outcomes: [['Shipped', true], ["Won't do", false], ['Duplicate', false]]
  ),
  Workflow::Template.new(
    key: :software, name: 'Software, flat', stages: [],
    blurb: 'One status per step, from triage to release.',
    statuses: [{ name: 'Triage', category: :triage },
               { name: 'Backlog', category: :not_started },
               { name: 'In progress', category: :in_progress },
               { name: 'In review', category: :in_progress, colour: 'teal' },
               { name: 'QA', category: :in_progress, colour: 'pink' },
               { name: 'Released', category: :done }],
    outcomes: [['Completed', true], ["Won't fix", false], ['Duplicate', false]]
  ),
  Workflow::Template.new(
    key: :support, name: 'Support desk', stages: [],
    blurb: 'Tickets, with two kinds of waiting.',
    statuses: [{ name: 'New', category: :triage },
               { name: 'Open', category: :in_progress },
               { name: 'Waiting on customer', category: :waiting },
               { name: 'Waiting on vendor', category: :waiting, colour: 'slate' },
               { name: 'Resolved', category: :done }],
    outcomes: [['Solved', true], ["Won't fix", false], ['Duplicate', false], ['Spam', false]]
  ),
  Workflow::Template.new(
    key: :sales, name: 'Sales pipeline', stages: [],
    blurb: 'Deals by stage. Lost deals stay where they dropped out.',
    statuses: [{ name: 'Lead', category: :triage },
               { name: 'Qualified', category: :not_started },
               { name: 'Demo booked', category: :in_progress, colour: 'teal' },
               { name: 'Proposal sent', category: :in_progress },
               { name: 'Negotiation', category: :in_progress, colour: 'orange' },
               { name: 'Signed', category: :done, closes: 'Won' }],
    outcomes: [['Won', true], ['Lost', false], ['No decision', false]]
  ),
  Workflow::Template.new(
    key: :hiring, name: 'Hiring', stages: [],
    blurb: 'Candidates through interviews to an offer.',
    statuses: [{ name: 'Applied', category: :triage },
               { name: 'Phone screen', category: :in_progress, colour: 'teal' },
               { name: 'Portfolio review', category: :in_progress, colour: 'blue' },
               { name: 'Final interview', category: :in_progress },
               { name: 'Offer', category: :in_progress, colour: 'pink' },
               { name: 'Hired', category: :done, closes: 'Hired' }],
    outcomes: [['Hired', true], ['Rejected', false], ['Withdrew', false]]
  ),
  Workflow::Template.new(
    key: :editorial, name: 'Editorial', stages: %w[Write Edit Publish],
    blurb: 'Stories through writing, editing and a legal check.',
    statuses: [{ name: 'Pitches', category: :triage },
               { name: 'Commissioned', category: :not_started, stage: 'Write' },
               { name: 'Drafting', category: :in_progress, stage: 'Write' },
               { name: 'Editing', category: :in_progress, stage: 'Edit', colour: 'teal' },
               { name: 'Legal review', category: :in_progress, stage: 'Edit', colour: 'orange' },
               { name: 'Scheduled', category: :in_progress, stage: 'Publish', colour: 'blue' },
               { name: 'Published', category: :done, stage: 'Publish', closes: 'Published' }],
    outcomes: [['Published', true], ['Spiked', false]]
  ),
  Workflow::Template.new(
    key: :approval, name: 'Approval gate', stages: [],
    blurb: 'Requests wait for sign-off before anyone acts on them.',
    statuses: [{ name: 'Requested', category: :triage },
               { name: 'Awaiting approval', category: :not_started, colour: 'purple' },
               { name: 'Approved', category: :not_started, colour: 'teal' },
               { name: 'Ordered', category: :in_progress },
               { name: 'Received', category: :done, closes: 'Delivered' }],
    outcomes: [['Delivered', true], ['Rejected', false], ['Cancelled', false]]
  )
].index_by(&:key).freeze
