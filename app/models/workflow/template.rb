# frozen_string_literal: true

# The built-in workflow definitions, taken from the nine the prototype on the
# `prototype/customisable-workflows` branch tested the model against (its TEMPLATES).
#
# A template is a public workflow Codaset owns (ADR 0004): `workflow` finds or builds it in
# Codaset's organisation, and every organisation uses it through a linked copy, so an improvement
# made to it is offered to everyone using it. A personal organisation starts on Simple to-do; a new
# organisation picks one from the gallery, Team kanban preselected. `create_for!` builds a plain,
# unlinked workflow from a definition, which the development seeds and tests use.
#
# A status is a hash: `name` and `category`, and optionally `colour` (the category's default when
# absent), `stage` (by name), `closes` (the name of the outcome that closes arriving cards),
# `limit` (a card limit that warns), `assignee` (needs an assignee first) and `roles` (the only
# roles that may move cards in). Board order is the order listed. The last Done status is final, as
# in the prototype. Outcomes are `[name, success]`. `edges`, when present, restricts movement to
# those moves, naming a status by "Stage/Name" or its name.
#
# Changing a definition here changes no workflow by itself: `sync!` (`bin/dev
# workflows:sync_templates`, run by `.hatchbox/post-deploy` and the seeds) applies
# each definition to its template workflow as a new version, which every linked copy is then
# offered. The template's parts are matched to the definition by name ("Stage/Name" for a status)
# and updated in place, so they keep the ids their copies' parts point at; renaming one here reads
# as removing it and adding another.
Workflow::Template = Data.define(:key, :name, :blurb, :stages, :statuses, :outcomes, :edges) do
  def self.fetch(key) = Workflow::Template::ALL.fetch(key.to_sym)

  # The template keys, in gallery order.
  def self.keys = Workflow::Template::ALL.keys

  def initialize(edges: nil, **) = super

  # Brings each template workflow level with its definition (Workflows::SyncTemplate), building
  # one that does not exist yet. Answers `{ key => :created | :updated | :unchanged }`.
  # Each template is found and synced inside one maintenance gate, so a deploy that overlaps a
  # dataset reset waits for it and then finds the replacement's template, never the old one.
  # SyncTemplate takes the gate again: the session already holds it, so that never waits.
  def self.sync!(templates = Workflow::Template::ALL.values)
    templates.to_h do |template|
      Dogfood::Maintenance.with_access(wait: true) { [template.key, sync_one!(template)] }
    end
  end

  def self.sync_one!(template)
    workflow = Workflow.find_by(template_key: template.key)
    return :created if workflow.nil? && template.workflow

    result = Workflows::SyncTemplate.call(workflow:, actor: nil, template:)
    raise "#{template.key}: #{result.message}" if result.refused? && result.reason != :unchanged

    result.ok? ? :updated : :unchanged
  end
  private_class_method :sync_one!

  # How a definition names a status: "Stage/Name" in a stage, else its name.
  def self.ref(stage, name) = [stage, name].compact.join('/')

  # A workflow, read as `#definition` describes one: its live parts only, in order.
  def self.definition_of(workflow)
    statuses = workflow.statuses.active.in_board_order
                       .includes(:stage, :closes_with_outcome, :roles).to_a
    refs = statuses.to_h { [it.id, ref(it.stage&.name, it.name)] }
    {
      name: workflow.name, movement: workflow.movement, stages: workflow.stages.map(&:name),
      outcomes: workflow.outcomes.active.in_order.map { [it.name, it.success] },
      roles: workflow.roles.active.in_order.map(&:name),
      statuses: statuses.map do |status|
        [refs[status.id], status.category, status.colour, status.final, status.card_limit,
         status.card_limit_blocks, status.requires_assignee, status.closes_with_outcome&.name,
         status.roles.reject(&:archived_at).map(&:name).sort]
      end,
      edges: workflow.allowed_moves.map { [refs[it.from_status_id], refs[it.to_status_id]] }.sort
    }
  end

  # The definition in the shape `.definition_of` reads a workflow in, with every default applied,
  # so the two compare equal exactly when the workflow is what the definition builds.
  def definition
    {
      name:, movement: edges ? 'restricted' : 'free', stages:,
      outcomes: outcomes.map { |outcome, success| [outcome, success] },
      roles: role_names,
      statuses: statuses.each_with_index.map do |status, index|
        [ref_of(status), status.fetch(:category).to_s, colour_of(status), index == final_index,
         status[:limit], false, status[:assignee] || false, status[:closes],
         (status[:roles] || []).sort]
      end,
      edges: (edges || {}).flat_map { |from, tos| tos.map { [from, it] } }.sort
    }
  end

  # Every role the statuses name, in the order they first name them.
  def role_names = statuses.flat_map { it[:roles] || [] }.uniq

  # The last Done status is final.
  def final_index = statuses.rindex { it[:category] == :done }

  def ref_of(status) = self.class.ref(status[:stage], status[:name])

  def colour_of(status) = status[:colour] || Status::DEFAULT_COLOURS.fetch(status[:category])

  # The public workflow in Codaset's organisation that organisations link to for this template.
  def workflow
    Workflow.find_by(template_key: key) ||
      create_for!(organisation: Organisation.codaset, template_key: key, sharing: :public)
  rescue ActiveRecord::RecordNotUnique
    Workflow.find_by!(template_key: key)
  end

  def create_for!(organisation:, organisation_default: false, **attributes)
    Workflow.transaction do
      workflow = Workflow.create!(organisation:, name:, organisation_default:,
                                  movement: edges ? :restricted : :free, **attributes)
      stages_by_name = stages.each_with_index.to_h do |stage, index|
        [stage, workflow.stages.create!(name: stage, position: index + 1)]
      end
      outcomes_by_name = outcomes.each_with_index.to_h do |(outcome, success), index|
        [outcome, workflow.outcomes.create!(name: outcome, success:, position: index + 1)]
      end
      roles_by_name = role_names.each_with_index.to_h do |role, index|
        [role, workflow.roles.create!(name: role, position: index + 1)]
      end
      final = final_index
      by_ref = statuses.each_with_index.to_h do |status, index|
        category = status.fetch(:category)
        created = workflow.statuses.create!(
          name: status.fetch(:name), category:, position: index + 1, final: index == final,
          colour: colour_of(status),
          stage: stages_by_name[status[:stage]], card_limit: status[:limit],
          requires_assignee: status[:assignee] || false,
          closes_with_outcome: status[:closes] && outcomes_by_name.fetch(status[:closes]),
          roles: (status[:roles] || []).map { roles_by_name.fetch(it) }
        )
        [[status[:stage], status[:name]].compact.join('/'), created]
      end
      edges&.each do |from, tos|
        tos.each do |to|
          workflow.allowed_moves.create!(from_status: by_ref.fetch(from),
                                         to_status: by_ref.fetch(to))
        end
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
    blurb: 'Pull work across a board, with limits on the busy columns.',
    statuses: [{ name: 'Backlog', category: :not_started, colour: 'grey' },
               { name: 'Ready', category: :not_started },
               { name: 'In progress', category: :in_progress, limit: 3 },
               { name: 'Review', category: :in_progress, colour: 'teal', limit: 2 },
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
               { name: 'In progress', category: :in_progress, assignee: true },
               { name: 'In review', category: :in_progress, colour: 'teal' },
               { name: 'QA', category: :in_progress, colour: 'pink' },
               { name: 'Released', category: :done }],
    outcomes: [['Completed', true], ["Won't fix", false], ['Duplicate', false]]
  ),
  Workflow::Template.new(
    key: :support, name: 'Support desk', stages: [],
    blurb: 'Tickets, with two kinds of waiting.',
    statuses: [{ name: 'New', category: :triage },
               { name: 'Open', category: :in_progress, assignee: true },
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
    blurb: 'Candidates through interviews. Only hiring managers make offers.',
    statuses: [{ name: 'Applied', category: :triage },
               { name: 'Phone screen', category: :in_progress, colour: 'teal' },
               { name: 'Portfolio review', category: :in_progress, colour: 'blue' },
               { name: 'Final interview', category: :in_progress },
               { name: 'Offer', category: :in_progress, colour: 'pink', roles: ['Hiring manager'] },
               { name: 'Hired', category: :done, closes: 'Hired' }],
    outcomes: [['Hired', true], ['Rejected', false], ['Withdrew', false]]
  ),
  Workflow::Template.new(
    key: :editorial, name: 'Editorial', stages: %w[Write Edit Publish],
    blurb: 'Stories through writing, editing and a legal check, in a fixed order.',
    statuses: [{ name: 'Pitches', category: :triage },
               { name: 'Commissioned', category: :not_started, stage: 'Write' },
               { name: 'Drafting', category: :in_progress, stage: 'Write' },
               { name: 'Editing', category: :in_progress, stage: 'Edit', colour: 'teal' },
               { name: 'Legal review', category: :in_progress, stage: 'Edit', colour: 'orange' },
               { name: 'Scheduled', category: :in_progress, stage: 'Publish', colour: 'blue',
                 roles: ['Legal'] },
               { name: 'Published', category: :done, stage: 'Publish', closes: 'Published' }],
    edges: { 'Pitches' => ['Write/Commissioned'],
             'Write/Commissioned' => ['Write/Drafting', 'Pitches'],
             'Write/Drafting' => ['Edit/Editing', 'Write/Commissioned'],
             'Edit/Editing' => ['Edit/Legal review', 'Write/Drafting'],
             'Edit/Legal review' => ['Publish/Scheduled', 'Edit/Editing'],
             'Publish/Scheduled' => ['Publish/Published', 'Edit/Legal review'] },
    outcomes: [['Published', true], ['Spiked', false]]
  ),
  Workflow::Template.new(
    key: :approval, name: 'Approval gate', stages: [],
    blurb: 'Requests need an approver’s sign-off before anyone acts on them.',
    statuses: [{ name: 'Requested', category: :triage },
               { name: 'Awaiting approval', category: :not_started, colour: 'purple' },
               { name: 'Approved', category: :not_started, colour: 'teal', roles: ['Approver'] },
               { name: 'Ordered', category: :in_progress },
               { name: 'Received', category: :done, closes: 'Delivered' }],
    edges: { 'Requested' => ['Awaiting approval'],
             'Awaiting approval' => %w[Approved Requested],
             'Approved' => ['Ordered'], 'Ordered' => %w[Received Approved] },
    outcomes: [['Delivered', true], ['Rejected', false], ['Cancelled', false]]
  )
].index_by(&:key).freeze
