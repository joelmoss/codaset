# frozen_string_literal: true

module Views
  # The docs home: the introduction from `pages/index.md`, a large search box, three ways in, and
  # every section of the nav.
  class WorkroomDocs::Home < Application
    controller_variable :site, :page

    CARDS = [
      { page: 'get-started/install', blurb: 'Download the app, or install the CLI on its own.' },
      { page: 'get-started/your-first-workroom',
        blurb: 'From adding a project to a merged pull request, in ten minutes.' },
      { page: 'guides/prepare-a-project',
        blurb: 'Scripts, local files and a run command, so every workroom is ready.' }
    ].freeze

    def page_title = 'Workroom docs'

    def view_template
      main(id: 'content', class: 'docs-content docs-home') do
        h1 { @page.title }
        div(class: 'prose') { safe(@page.html) }
        button(type: 'button', class: 'home-search', data: { docs_search_open: true }) do
          span { 'Search the docs' }
          kbd { '⌘K' }
        end
        div(class: 'cards') do
          CARDS.each do |card|
            entry = @site.entry(card[:page]) || next
            a(href: ::WorkroomDocs.url(card[:page]), class: 'card') do
              h2 { entry[:title] }
              p { card[:blurb] }
            end
          end
        end
        sections
      end
    end

    private

      def sections
        div(class: 'sections') do
          @site.nav.each do |group|
            section do
              h2 { group[:title] }
              ul do
                group[:pages].each do |entry|
                  li { a(href: ::WorkroomDocs.url(entry[:page])) { entry[:title] } }
                end
              end
            end
          end
        end
      end
  end
end
