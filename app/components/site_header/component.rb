# frozen_string_literal: true

module Components
  class SiteHeader::Component < Application
    def view_template
      header class: :@base do
        div class: :@wordmark do
          a(href: :root) { 'Codaset' }
        end
        Proscenium::UI::Breadcrumbs with_home: false
      end
    end
  end
end
