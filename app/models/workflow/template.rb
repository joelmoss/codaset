# frozen_string_literal: true

# The built-in workflow definitions a new organisation is seeded from, taken from the prototype on
# the `prototype/customisable-workflows` branch. Until the gallery exists (slice 7), Codaset
# seeds new organisations: Simple to-do for a personal organisation and Team kanban for any other.
# Staged delivery, which has a Triage status, stages and a Waiting status, is what the development
# seeds give one busy project so every part of the board has something to show.
#
# Plain data rather than rows. The prototype's auto-close and card limits are left out on purpose:
# neither exists yet, and a definition that named them would promise behaviour nothing delivers.
#
# Status definitions are `[name, category]`, `[name, category, colour]` or, in a staged workflow,
# `[name, category, colour, stage]`, with a nil colour meaning the category's default. Outcomes
# are `[name, success]`. Board order is the order listed.
Workflow::Template = Data.define(:key, :name, :stages, :statuses, :outcomes) do
  def self.fetch(key) = Workflow::Template::ALL.fetch(key)

  def create_for!(organisation:, organisation_default: false)
    Workflow.transaction do
      workflow = Workflow.create!(organisation:, name:, organisation_default:)
      stages_by_name = stages.each_with_index.to_h do |stage, index|
        [stage, workflow.stages.create!(name: stage, position: index + 1)]
      end
      statuses.each_with_index do |(status, category, colour, stage), index|
        workflow.statuses.create!(name: status, category:, position: index + 1,
                                  colour: colour || Status::DEFAULT_COLOURS.fetch(category),
                                  stage: stages_by_name[stage])
      end
      outcomes.each_with_index do |(outcome, success), index|
        workflow.outcomes.create!(name: outcome, success:, position: index + 1)
      end
      workflow
    end
  end
end

Workflow::Template::ALL = [
  Workflow::Template.new(
    key: :simple_todo, name: 'Simple to-do', stages: [],
    statuses: [['To do', :not_started], ['Done', :done]],
    outcomes: [['Done', true], ['Dropped', false]]
  ),
  Workflow::Template.new(
    key: :team_kanban, name: 'Team kanban', stages: [],
    statuses: [['Backlog', :not_started, 'grey'], ['Ready', :not_started],
               ['In progress', :in_progress], ['Review', :in_progress, 'teal'],
               ['Done', :done]],
    outcomes: [['Shipped', true], ["Won't do", false], ['Duplicate', false]]
  ),
  Workflow::Template.new(
    key: :staged_delivery, name: 'Staged delivery', stages: %w[Plan Build QA Release],
    statuses: [
      ['Triage', :triage],
      *%w[Plan Build QA Release].flat_map do |stage|
        [['To do', :not_started, nil, stage], ['Doing', :in_progress, nil, stage],
         ['Done', :done, nil, stage]]
      end,
      ['On hold', :waiting, 'slate']
    ],
    outcomes: [['Shipped', true], ["Won't do", false], ['Duplicate', false]]
  )
].index_by(&:key).freeze
