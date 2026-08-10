# frozen_string_literal: true

module Views
  class Pages::LandingPage < Application
    def theme = 'dark'

    def view_template
      main do
        img src: '/images/mark.svg', width: 60
      end
    end
  end
end
