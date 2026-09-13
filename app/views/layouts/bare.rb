# frozen_string_literal: true

module Views
  # Renders a view with no document around it — no <html>, no <head>, no site chrome.
  #
  # Used for the sync refetch path, where the response is one `<sync-stream>` element that the
  # client parses and morphs into the page it already has. Sending the full layout there would ship
  # the header, the flash and every script tag on every update, all of it discarded.
  #
  # Selected by assigning `@layout` in the controller. Note that `@layout = false` does NOT work:
  # Phlexible's AutoLayout does `controller_assigned_layout || resolved_layout`, so a falsy
  # assignment falls straight through to the default layout.
  class Layouts::Bare < Phlex::HTML
    extend Literal::Properties

    prop :view, _Any, :positional

    def view_template(&) = yield
  end
end
