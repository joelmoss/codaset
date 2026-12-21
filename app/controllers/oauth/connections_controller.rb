# frozen_string_literal: true

# The apps the signed-in user has allowed to use their account, one row per grant, each of which
# they can disconnect. Disconnecting revokes the grant's tokens, so the app must ask again.
class Oauth::ConnectionsController < ApplicationController
  def index
    grants = Oauth::Grant.for_user(Current.user).preload(:application, :authorization_code)
    render Views::Oauth::Connections::Index.new(grants: grants.to_a)
  end

  # Somebody else's grant, or one already gone, is a 404 (RecordNotFound), like any record the
  # user cannot see.
  def destroy
    grant = Oauth::Grant.revoke!(Current.user, params[:id])
    notice = t('flash.oauth.disconnected', app: grant.client_name)
    redirect_to oauth_connections_path, status: :see_other, notice:
  end
end
