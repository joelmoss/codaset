# frozen_string_literal: true

module Components
  class SiteHeader::Component < Application
    def view_template
      header class: :@base do
        div class: :@wordmark do
          a(href: :root) { 'Codaset' }
        end
        Proscenium::UI::Breadcrumbs with_home: false
        div class: :@actions do
          a(href: :new_card, class: :@create_card) { 'Create card' }
        end
      end
    end
  end
end
