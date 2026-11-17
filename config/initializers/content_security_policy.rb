# frozen_string_literal: true

# Be sure to restart your server when you modify this file.

# Define an application-wide content security policy.
# See the Securing Rails Applications Guide for more information:
# https://guides.rubyonrails.org/security.html#content-security-policy-header

Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src :self, :https
    # Stated explicitly rather than inherited from default_src. Per CSP3 `'self'` does match
    # wss:// on an https document, so the Action Cable connection works either way today — but it
    # rests entirely on that one token, since the `https:` scheme source does NOT cover `wss:`.
    # Tightening default_src later would silently kill live updates.
    policy.connect_src :self, :https, :wss
    policy.font_src    :self, :https, :data
    policy.img_src     :self, :https, :data
    policy.object_src  :none
    policy.script_src  :self, :https
    policy.style_src   :self, :https
    # Specify URI for violation reports
    # policy.report_uri "/csp-violation-report-endpoint"
  end

  # Generate session nonces for permitted importmap, inline scripts, and inline styles. A visitor
  # with no session yet (the first request to a public page: /workroom, the docs) has no session
  # id, and an empty one renders as `'nonce-'`, which browsers ignore, so every inline script was
  # blocked. Those requests get a random nonce of their own instead.
  config.content_security_policy_nonce_generator = lambda do |request|
    request.session.id.to_s.presence || SecureRandom.base64(16)
  end
  config.content_security_policy_nonce_directives = %w[script-src style-src]

  # Automatically add `nonce` to `javascript_tag`, `javascript_include_tag`, and
  # `stylesheet_link_tag` if the corresponding directives are specified in
  # `content_security_policy_nonce_directives`.
  # config.content_security_policy_nonce_auto = true

  # Report violations without enforcing the policy.
  # config.content_security_policy_report_only = true
end
