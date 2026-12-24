# frozen_string_literal: true

# Creates a card as a child of this one, in its organisation. The card and its link are saved
# together or not at all.
#
# The child is given unsaved, and keeps the reason on its errors when it is refused, so a form can
# show it beside what was typed. A workflow its project does not offer gives way to that project's
# default, or the organisation's when it has no project.
#
# Creating a card takes its workflow, project and status, then Card::SetParent takes the cards:
# the one lock order (LockOrder, ADR 0005).
class Card::CreateChild < Card::Command
  prop :child, ::Card

  def perform
    @child.organisation = @card.organisation
    @child.creator = @actor
    chosen = @child.starting_workflow_id
    offered = @child.available_workflows.exists?(id: @child.starting_workflow_id.presence)
    @child.starting_workflow_id = nil if !offered

    refuse!(:invalid, message: @child.errors.full_messages.to_sentence) if !@child.save
    @child.placement_warnings.each { |key, interpolations| warn!(key, **interpolations) }
    link = Card::SetParent.call(card: @child, actor: @actor, parent: @card)
    refuse_link(link, chosen) if link.refused?
    @child
  end

  private

    # Locking the new card read it back, without the workflow its creator chose.
    def refuse_link(result, chosen)
      @child.starting_workflow_id = chosen
      @child.errors.add(:base, result.reason, message: result.message)
      adopt(result)
    end
end
