# frozen_string_literal: true

# A card's parent and children (WORKFLOW.md): reading a parent's children in its own order, and the
# commands that change them. Each names other cards by id only, looked up among the ones the caller
# can see, so a card they cannot is not found rather than named.
module Api::V1::CardChildren
  def children
    parent = Card.visible_to(Current.user).find(params[:id])
    render_cards(parent.children.with_current_status, by: :child_position, direction: :asc)
  end

  def create_child
    mutate('CreateChild', status: :created) do |parent, body|
      # A project not named is the parent's, and null is none, as the form in the app starts out.
      project = parent.project
      project = organisation_project(parent, body['project_id']) if body.key?('project_id')
      workflow_id = body['workflow_id'] || parent.workflow.id
      fields = { 'type' => parent.type, **body.slice('title', 'description', 'type') }
      child = Card.new(fields.merge(project:, starting_workflow_id: workflow_id))
      result = Card::CreateChild.call(card: parent, actor: Current.user, child:)
      check_command!(result)
      mutation_result(card_detail(child), warnings: result.warnings)
    end
  end

  def set_parent
    mutate('SetParent') do |card, body|
      parent = Card.visible_to(Current.user).find(body['parent_id']) if body['parent_id']
      result = Card::SetParent.call(card:, actor: Current.user, parent:,
                                    original_parent_id: body.fetch('original_parent_id'))
      action_result(card, result)
    end
  end

  def reorder_child
    mutate('ReorderChild') do |parent, body|
      result = Card::ReorderChild.call(card: parent, actor: Current.user,
                                       child_id: body.fetch('child_id'),
                                       before: body['before_id'], after: body['after_id'])
      check_command!(result)
      mutation_result(card_detail(parent))
    end
  end

  private

    def organisation_project(card, id) = id && card.organisation.projects.find(id)
end
