# frozen_string_literal: true

module Views
  class Layouts::Application < Layouts::Base
    def body(&)
      super do
        render Components::SiteHeader::Component
        yield
        render Proscenium::UI::Flash
      end
    end
  end
end
