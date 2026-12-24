# frozen_string_literal: true

# For tests that commit. A project's codes and its cards' numbers outlive it on purpose (ADR 0006),
# so deleting it leaves them for the tests that follow.
module ProjectCleanupHelper
  def destroy_with_numbers!(project)
    project.destroy!
    [CardNumber, ProjectCode].each { it.where(project_id: project.id).delete_all }
  end
end
