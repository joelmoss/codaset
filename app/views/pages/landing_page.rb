# frozen_string_literal: true

module Views
  # The public front door: the hand and the name on a field of Forest, as the hand is on the app
  # icon. The page is Forest in both colour schemes, so it uses the mark's fixed on-Forest tones
  # rather than the mark itself, whose colours follow the OS.
  class Pages::LandingPage < Application
    def theme_colour = Layouts::Base::FOREST

    def view_template
      main do
        img src: '/images/mark-on-forest.svg', alt: '', class: :mark
        h1 { 'Codaset' }
      end
    end
  end
end
