# frozen_string_literal: true

# Workroom lives at workroom.computer, built from its own repo (joelmoss/workroom#854). Every old
# Workroom URL (`/workroom`, `/workroom/docs/...`, `/workroom/download`) answers with one permanent
# redirect to the mapped workroom.computer URL, with its query string, on whichever host asked
# (codaset.dev and codaset.app both), so codaset.dev never hops through codaset.app first. It is
# middleware, ahead of everything, because the redirect is the same signed in or out, WIP or not,
# and a route's `redirect` cannot choose 308 for a write.
#
# 301 for GET and HEAD, which clients rewrite to GET anyway; 308 for everything else, which keeps
# the method and body.
class WorkroomRedirect
  TARGET = 'https://workroom.computer'
  PATH = %r{\A/workroom(?:/(?<rest>.*))?\z}m

  def initialize(app)
    @app = app
  end

  def call(env)
    match = PATH.match(env['PATH_INFO'].to_s)
    return @app.call(env) if match.nil?

    location = "#{TARGET}/#{match[:rest]}"
    location += "?#{env['QUERY_STRING']}" if env['QUERY_STRING'].present?
    status = %w[GET HEAD].include?(env['REQUEST_METHOD']) ? 301 : 308
    [status, { 'location' => location, 'content-type' => 'text/plain', 'content-length' => '0' },
     []]
  end
end

Rails.application.config.middleware.insert_before 0, WorkroomRedirect
