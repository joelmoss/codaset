# frozen_string_literal: true

module Views
  # Signed-in pages of the Workroom broker that hold lists (Workroom access): the Codaset mark,
  # who is signed in and a sign-out link across the top, then one left-aligned column that scrolls
  # normally. Layouts::Sessions stays for single-step pages, whose centred box suits one form.
  class Layouts::Account < Layouts::Base
    include Phlex::Rails::Helpers::ButtonTo

    def body(&)
      super do
        header do
          a(href: workroom_account_path) do
            img(src: '/images/mark.svg', alt: 'Codaset', class: :mark)
          end
          if (user = Current.user)
            p do
              login = user.github_identity&.login
              span { [user.email_address, login && "@#{login}"].compact.join(' · ') }
              button_to 'Sign out', workroom_session_path, method: :delete,
                                                           form: { data: { as: 'link' } }
            end
          end
        end
        main(id: 'main', &)
        render Proscenium::UI::Flash
      end
    end
  end
end
