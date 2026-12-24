# frozen_string_literal: true

# Creates a card as a child of this one, in its organisation and unassigned. The card and its link
# are saved together or not at all.
#
# The child is given unsaved, and keeps the reason on its errors when it is refused, so a form can
# show it beside what was typed. A workflow its project does not offer gives way to that project's
# default, or the organisation's when it has no project.
#
# Everything is locked before the card is created, in the one order (LockOrder, ADR 0005): creating
# it takes its workflow, project and status, and Card::SetParent then takes the parent's status too,
# which may come before the child's.
class Card::CreateChild < Card::Command
  prop :child, ::Card

  def perform
    @child.organisation = @card.organisation
    @child.assignee = nil
    @child.creator = @actor
    @chosen = @child.starting_workflow_id
    # Deleted since the form was opened. Without this the insert would break its foreign key.
    refuse_child!(:project_missing) if @child.project_id && @child.project.nil?
    offered = @child.available_workflows.exists?(id: @chosen.presence)
    @child.starting_workflow_id = nil if !offered

    lock_in_order!(shared: [@child.workflow], projects: [@child.project],
                   statuses: [@child.workflow&.entry_status, @card.status])
    if !@child.save
      @child.starting_workflow_id = @chosen
      refuse!(:invalid, message: @child.errors.full_messages.to_sentence)
    end
    @child.placement_warnings.each { |key, interpolations| warn!(key, **interpolations) }
    link = Card::SetParent.call(card: @child, actor: @actor, parent: @card)
    refuse_child!(link.reason, **link.interpolations) if link.refused?
    @child
  end

  private

    # Locking the new card read it back, without the workflow its creator chose. An error message is
    # interpolated again when it is read, so a title in it must not look like a key.
    def refuse_child!(reason, **interpolations)
      @child.starting_workflow_id = @chosen
      message = I18n.t(reason, scope: 'commands.refused', **interpolations)
      @child.errors.add(:base, reason, message: message.gsub('%{', '%%{'))
      refuse!(reason, **interpolations)
    end
end
