# frozen_string_literal: true

module Organisations
  # Deletes an organisation, with its projects, cards and workflows. Only an admin may: it takes
  # everyone's work with it, and nothing brings it back. Any member may still delete one project,
  # which leaves its cards (Projects::Destroy).
  #
  # How it is taken apart is the model's to say (Organisation#delete_projects), and so is that a
  # personal organisation cannot be deleted at all, by anyone.
  class Destroy < ApplicationCommand
    prop :organisation, ::Organisation
    prop :actor, ::User

    private

      def perform
        refuse!(:delete_needs_admin) if !@organisation.admin?(@actor)

        @organisation.destroy!
      end
  end
end
