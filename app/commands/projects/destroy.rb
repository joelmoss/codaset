# frozen_string_literal: true

module Projects
  # Deletes a project. Its cards are not deleted with it: each is detached — left with no project,
  # at the status it is in — and that is a step in the card's history like any relocation (ADR
  # 0005), so this is a command like every other write that moves a card, not a model callback.
  #
  # Any member of the project's organisation may delete it, as anyone who can see a project could
  # before this was a command; a nil actor is Codaset itself. Unlike Projects::Command it does not
  # ask for a workflow manager: the workflows themselves belong to the organisation and are left
  # exactly as they were.
  #
  # In the one lock order (LockOrder, ADR 0005), all up front:
  #
  # - the project's workflows, shared, so an archive of one takes turns with this rather than
  #   finding the project gone after collecting it;
  # - the project itself FOR UPDATE (`deleted_projects:`), which its DELETE needs — taken from the
  #   start rather than upgraded to, so a card insert waiting on it cannot deadlock against it;
  # - every status of its workflows, read again under the project's lock, which every change to
  #   them takes, so no move is halfway through renumbering a column;
  # - then its cards, one at a time in id order (LockOrder.each_card), each asked again, under its
  #   own lock, whether it is still in this project. A card relocated away between the read and
  #   its lock is skipped: it is somewhere else now, and its history must not say it left here.
  #
  # Each card still here is detached through its own save, which signals its stream and the
  # occupancy it leaves and joins (Card::OccupancySignals), and gets a `relocate` event out of this
  # project, named by value as Card::Relocate names it. The event is what moves the card's history
  # number on, so an Undo older than the deletion is refused rather than pulling the card back.
  #
  # Then the project is destroyed with what is left of it. `has_many :cards` restricts, so
  # destroying a project anywhere else, with cards still in it, raises rather than detaching them
  # with no history and no locks.
  class Destroy < ApplicationCommand
    prop :project, ::Project
    prop :actor, _Nilable(::User)

    def perform
      refuse!(:not_visible) if @actor&.organisation_ids&.exclude?(@project.organisation_id)

      statuses = lock_project
      LockOrder.each_card(::Card.where(project_id: @project.id), at: statuses) { detach(it) }
      # A loaded association would answer the restriction from memory rather than the table.
      @project.cards.reset
      @project.destroy!
      # A workflow's pages name the projects using it, and a ProjectWorkflow row signals nothing.
      ::Workflow.where(id: statuses.map(&:workflow_id)).find_each do |workflow|
        Sync::Buffer.add(workflow, operation: :update)
      end
      @project
    end

    private

      # Answers every status of the project's workflows, locked.
      def lock_project
        lock_in_order!(shared: @project.workflows.to_a, deleted_projects: [@project])
        workflow_ids = @project.project_workflows.reload.select(:workflow_id)
        statuses = ::Status.where(workflow_id: workflow_ids).to_a
        lock_in_order!(statuses:)
        statuses
      end

      # Saved without validations: losing a project is never invalid, and a rule about something
      # else — an assignee who has since left the organisation — must not stop the project being
      # deleted. Callbacks still run, so the card signals for itself.
      def detach(card)
        card.project = nil
        card.save!(validate: false)
        details = { from_project_id: @project.id, from_project_name: @project.name,
                    to_project_id: nil, to_project_name: nil }
        card.events.create!(action: 'relocate', actor: @actor, details:)
      end
  end
end
