# frozen_string_literal: true

# The signed-in consent screen for OAuth clients (an MCP client such as Claude). GET shows what the
# client asks for; POST approves or denies it and sends the browser back to the client.
#
# The client's standard fields are read only from the GET query, and only the permitted ones. The
# consent form carries them back signed, for this user and for an hour, so a POST cannot add or
# change a field, nor be replayed by somebody else. Consent is asked every time: an earlier grant
# never skips this screen.
class Oauth::AuthorizationsController < ApplicationController
  FIELDS = %w[response_type client_id redirect_uri scope state code_challenge
              code_challenge_method resource].freeze
  PAYLOAD_EXPIRY = 1.hour

  before_action :protect_consent
  rescue_from Oauth::InvalidRequest, with: :render_invalid

  def new
    @authorization = Oauth::Authorization.new(request, Current.user, query_fields)
    render Views::Oauth::Authorizations::New.new(authorization: @authorization,
                                                 payload: sign(query_fields))
  end

  def create
    fields = verified_fields
    return render_invalid if !fields

    authorization = Oauth::Authorization.new(request, Current.user, fields)
    url = case params[:decision]
          when 'approve' then authorization.approve(read_only: params[:access] != 'requested')
          when 'deny' then authorization.deny
          else return render_invalid
          end

    redirect_to url, allow_other_host: true, status: :see_other
  end

  private

    # Under private access a signed-out request is normally a 404, so a stranger learns nothing.
    # The consent screen is where a client sends somebody to sign in, so a GET (and only a GET,
    # whose URL can be returned to) goes to sign-in and comes back here once it succeeds.
    def request_authentication
      policy = PrivateAccess.current
      return super if !request.get?
      return hide_private_page if policy && !policy.enabled?
      return head :bad_request if request.fullpath.bytesize > 2048

      session[:return_to_after_authenticating] = request.fullpath
      redirect_to new_session_path
    end

    # Never cached, never framed: the page holds a signed consent payload, and a framed approve
    # button could be clicked by a page the user cannot see.
    def protect_consent
      no_store
      response.set_header('X-Frame-Options', 'DENY')
      response.set_header('X-Robots-Tag', 'noindex') if PrivateAccess.current
      @layout = Views::Layouts::Sessions
    end

    def query_fields
      @query_fields ||= request.query_parameters.slice(*FIELDS)
    end

    def sign(fields)
      verifier.generate(fields, purpose:, expires_in: PAYLOAD_EXPIRY)
    end

    def verified_fields
      fields = verifier.verified(params[:payload].to_s, purpose:)
      fields.slice(*FIELDS) if fields.is_a?(Hash)
    end

    def verifier = Rails.application.message_verifier('oauth/authorize')

    def purpose = "oauth_authorize:#{Current.user.id}"

    def render_invalid
      @layout = Views::Layouts::Sessions::Error
      render Views::Oauth::Authorizations::Invalid.new, status: :bad_request
    end
end
