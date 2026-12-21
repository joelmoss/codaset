# frozen_string_literal: true

Doorkeeper.configure do
  orm :active_record
  grant_flows %w[authorization_code]
  force_pkce
  pkce_code_challenge_methods %w[S256]
  hash_token_secrets
  hash_application_secrets
  use_refresh_token
  access_token_expires_in 15.minutes
  default_scopes :read
  optional_scopes :'cards:write', :'comments:write'
  force_ssl_in_redirect_uri { |uri| !Oauth.loopback?(uri) }
end
