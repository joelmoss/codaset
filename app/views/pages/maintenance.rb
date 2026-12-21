# frozen_string_literal: true

module Views
  class Pages::Maintenance < Application
    def page_title = 'Maintenance in progress · Codaset'

    def view_template
      h1 { 'Maintenance in progress' }
      p { 'Codaset is updating your workspace. Try signing in again in a few minutes.' }
      a(:button, href: :new_session) { 'Sign in' }
    end
  end
end
