# frozen_string_literal: true

module Views
  class Layouts::Sessions < Layouts::Base
    # Proscenium skips sideloaded assets on error responses.
    class Error < Layouts::Sessions
      def head
        super { include_stylesheet('app/views/layouts/sessions.css') }
      end
    end

    def body(&)
      super do
        main do
          div do
            div do
              a(href: :root) { img(src: '/images/mark.svg', alt: 'Codaset', class: :mark) }
            end
            div(&)
          end
        end
        render Proscenium::UI::Flash
      end
    end
  end
end
