# frozen_string_literal: true

# Renders a Phlex view or component without an HTTP request.
#
# Every module in this app reaches Rails through a view context: `form_with` and the route helpers
# are Rails helpers proxied to it, and Proscenium's sideloading asks it for the controller during
# `before_template`. Off a request there is none, so the only way to reach roughly 2,700 lines of
# Ruby used to be a full round trip — router, session, authentication, controller, layout — and
# every assertion about rendered markup had to live in a controller test regardless of what it was
# really testing.
#
# The controller is bare, so `Current` is not set. A module reading `Current.user` needs the test
# to set it — see SessionTestHelper — rather than expecting the seam to guess a viewer.
#
# Components, which take their props explicitly, are what this is for. A `Views::*` class renders
# through it too, but its controller ivars are all nil and `Phlexible::Rails::AutoLayout` composes
# nothing, so a view test here can assert an empty-state render no real request would produce, and
# pass. Assert a view's markup through a request until that gap is closed.
#
# The seam is a view context built from a bare controller rather than a fake: `render_in` is
# phlex-rails' own entry point, the same one ActionView calls, so the module renders through the
# real path. Anything less — calling `call` with a hand-built context — silently loses the capture
# wrapper, and a `form_with` block then writes its contents *outside* the form element. That
# markup is wrong in a way no assertion about the fields inside it would notice.
module PhlexRenderTestHelper
  # The rendered module, parsed. A fragment rather than a document, because a module renders a
  # fragment — wrapping it in <html><body> would let a selector match markup the module never
  # emitted.
  def render_module(component) = Nokogiri::HTML5.fragment(component.render_in(view_context))

  # One controller instance per test, so the sideload bookkeeping a render leaves on it behaves as
  # it does in a request. The routes are attached explicitly: a controller built by hand has no
  # request environment, and without them every path helper raises.
  def view_context
    @view_context ||= begin
      controller = ApplicationController.new
      controller.request = ActionDispatch::TestRequest.create
      controller.request.env['action_dispatch.routes'] = Rails.application.routes
      controller.view_context
    end
  end
end
