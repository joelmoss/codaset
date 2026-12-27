# frozen_string_literal: true

# Making a member of the organisation an admin of one project, or stopping them being one, from the
# project's settings. Written through Projects::SetAdmin, which decides who may.
class ProjectAdminsController < ApplicationController
  def update
    organisation = Current.user.organisations.find(params[:organisation_id])
    project = organisation.projects.find(params[:project_id])
    admin = boolean_param(:admin)
    result = Projects::SetAdmin.call(project:, actor: Current.user, user_id: params[:id].to_s,
                                     admin:)
    # Asked afterwards: somebody who has just stopped being an admin has no such section.
    to = lambda { |_|
      next [organisation, project] if !project.admin?(Current.user)

      settings_organisation_project_path(organisation, project, 'admins')
    }
    redirect_after_command(result, to:, refused_to: [organisation, project]) do |member|
      t("flash.project_admins.update.#{admin ? 'on' : 'off'}",
        person: member.user.email_address, project: project.name)
    end
  end
end
