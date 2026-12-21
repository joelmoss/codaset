# frozen_string_literal: true

# The apps the signed-in user has allowed to use their account, one row per grant, each of which
# they can disconnect. Disconnecting revokes the grant's tokens, so the app must ask again.
class Oauth::ConnectionsController < ApplicationController
  DISCONNECTED = 'App disconnected. It can no longer use your account until you allow it again.'

  def index
    render Views::Oauth::Connections::Index.new(grants: Oauth::Grant.for_user(Current.user).to_a)
  end

  # Somebody else's grant, or one already gone, is a 404 (RecordNotFound), like any record the
  # user cannot see.
  def destroy
    Oauth::Grant.revoke!(Current.user, params[:id])
    redirect_to oauth_connections_path, status: :see_other, notice: DISCONNECTED
  end
end
