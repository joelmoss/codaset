# frozen_string_literal: true

module Views
  # The page a writer sends to their org admin when the Workroom GitHub App is not installed on
  # the org (CEO E4; design D8, D14, D16). In the /workroom page's style, since both readers arrive
  # expecting Workroom. Admin first: the heading and primary button are theirs; the writer gets
  # one line and a Copy link button. Static: it shows no status and calls nothing.
  class Pages::Install < Application
    prop :owner, String
    prop :install_url, String

    def theme = 'dark'
    def page_title = "Connect #{@owner} repositories to Workroom"

    def view_template
      a(class: 'skip-link', href: '#main') { 'Skip to content' }
      header(class: 'broadcast-header', aria: { label: 'Site header' }) do
        div do
          a(class: 'brand', href: workroom_path, aria: { label: 'Workroom home' }) do
            render Pages::Workroom::BrandMark.new
            span { 'Workroom' }
          end
        end
      end

      main(id: 'main') do
        hero
        permissions
      end

      footer do
        div do
          div(class: 'codaset-credit') { span { 'Workroom by Codaset' } }
          a(href: workroom_path) { 'About Workroom' }
        end
        p { 'Developed with Style' }
      end
    end

    private

      def hero
        section(class: 'hero', aria: { labelledby: 'install-title' }) do
          h1(id: 'install-title', class: 'install-headline') do
            "Connect #{@owner} repositories to Workroom"
          end
          div(class: 'writer') do
            p(class: 'platform-note') { "Not an admin of #{@owner}? Send this page to one." }
            button(type: 'button', class: 'button', data: { copy_link: true }) { 'Copy link' }
            span(class: 'copied', aria: { live: 'polite' })
            input(class: 'copy-fallback', type: 'text', readonly: true, hidden: true,
                  value: request.url, aria: { label: 'Link to this page' })
          end
          div(class: 'hero-copy') do
            div do
              p do
                "Workroom's GitHub App lets remote workrooms push to the #{@owner} repositories " \
                  'you choose, for people who can already write to them.'
              end
            end
          end
          p { a(class: 'button button-primary', href: @install_url) { 'Install on GitHub' } }
          p(class: 'platform-note') { "On GitHub, choose #{@owner}, then select the repositories." }
        end
      end

      def permissions
        section(class: 'about', aria: { labelledby: 'permissions-title' }) do
          h2(id: 'permissions-title') { "What the App can and can't do" }
          div(class: 'can') do
            div do
              p { strong { 'Can' } }
              ul do
                li { 'Read and write the contents of repositories you select' }
                li { 'Update workflow files in those repositories' }
              end
            end
            div do
              p { strong { "Can't" } }
              ul do
                li { 'Change organisation settings or members' }
                li { "Touch repositories you don't select" }
              end
            end
          end
          p do
            'Orgs that restrict GitHub access to an IP allow list are not supported yet.'
          end
        end
      end
  end
end
