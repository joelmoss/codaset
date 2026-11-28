# frozen_string_literal: true

# Making a member of an organisation an admin, or stopping them being one (ADR 0004), from the
# members list on the organisation's settings page. Written through Organisations::SetAdmin, which
# decides who may and keeps the organisation's last admin.
class OrganisationMembersController < ApplicationController
  def update
    organisation = Current.user.organisations.find(params[:organisation_id])
    admin = ActiveModel::Type::Boolean.new.cast(params[:admin]) || false
    result = Organisations::SetAdmin.call(organisation:, actor: Current.user,
                                          user_id: params[:id].to_s, admin:)
    if result.ok?
      flash[:notice] = t("flash.organisation_members.update.#{admin ? 'on' : 'off'}",
                         person: result.value.user.email_address)
    else
      flash[:alert] = result.message
    end
    redirect_to edit_organisation_path(organisation, anchor: 'members'), status: :see_other
  end
end
