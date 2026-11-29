# frozen_string_literal: true

module Workflows
  # Makes movement free or restricted. Restricting a workflow that allows no moves yet allows every
  # one, as the prototype does, so turning it on stops nothing until somebody unticks a move;
  # restricting one that has moves keeps them, so going free and back loses nothing.
  class SetMovement < Command
    prop :movement, String

    def self.editor_section = :movement

    def perform
      refuse!(:movement_invalid) if ::Workflow.movements.exclude?(@movement)

      record(variant: @movement)
      @workflow.movement = @movement
      save!(@workflow)
      MovePresets.apply(@workflow, 'all') if @workflow.restricted? && MovePresets.none?(@workflow)
      @workflow
    end
  end
end
