# frozen_string_literal: true

module Views
  # The Workroom docs' frame: a header with search and the theme button, the sidebar from the docs'
  # nav, and the search dialog. The page itself (Views::WorkroomDocs::*) renders the content and
  # its "On this page" column. Codaset's reading style (DESIGN.md) with Workroom's mark and yellow,
  # in light and dark.
  class Layouts::Docs < Layouts::Base
    controller_variable :site, :page

    # The header's icons. An HTML view can't call SVG elements inside `svg { }` (see
    # Views::Pages::Workroom::DownloadIcon), so each is a Phlex::SVG of its own.
    #
    # Auto, Light and Dark, from Lucide (ISC). Circles are written as paths.
    class ThemeIcon < Phlex::SVG
      STROKE = { fill: 'none', stroke: 'currentColor', stroke_width: 2, stroke_linecap: 'round',
                 stroke_linejoin: 'round' }.freeze
      PATHS = {
        auto: ['M2 12a10 10 0 1 0 20 0a10 10 0 1 0-20 0', 'M12 18a6 6 0 0 0 0-12v12z'],
        light: ['M8 12a4 4 0 1 0 8 0a4 4 0 1 0-8 0', 'M12 2v2', 'M12 20v2', 'm4.93 4.93 1.41 1.41',
                'm17.66 17.66 1.41 1.41', 'M2 12h2', 'M20 12h2', 'm6.34 17.66-1.41 1.41',
                'm19.07 4.93-1.41 1.41'],
        dark: ['M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z']
      }.freeze

      def initialize(name) = @name = name

      def view_template
        svg(viewBox: '0 0 24 24', class: "theme-#{@name}", aria: { hidden: 'true' }, **STROKE) do
          PATHS.fetch(@name).each { path d: it }
        end
      end
    end

    # GitHub's mark (Octicons' mark-github).
    class GitHubMark < Phlex::SVG
      PATH = [
        'M8 0c4.42 0 8 3.58 8 8a8.013 8.013 0 0 1-5.45 7.59c-.4.08-.55-.17-.55-.38',
        '0-.27.01-1.13.01-2.2 0-.75-.25-1.23-.54-1.48 1.78-.2 3.65-.88 3.65-3.95',
        '0-.88-.31-1.59-.82-2.15.08-.2.36-1.02-.08-2.12 0 0-.67-.22-2.2.82-.64-.18-1.32-.27-2-.27',
        '-.68 0-1.36.09-2 .27-1.53-1.03-2.2-.82-2.2-.82-.44 1.1-.16 1.92-.08 2.12-.51.56-.82',
        '1.28-.82 2.15 0 3.06 1.86 3.75 3.64 3.95-.23.2-.44.55-.51 1.07-.46.21-1.61.55-2.33-.66',
        '-.15-.24-.6-.83-1.23-.82-.67.01-.27.38.01.53.34.19.73.9.82 1.13.16.45.68 1.31 2.69.94',
        '0 .67.01 1.3.01 1.49 0 .21-.15.45-.55.38A7.995 7.995 0 0 1 0 8c0-4.42 3.58-8 8-8Z'
      ].join(' ').freeze

      def view_template
        svg(viewBox: '0 0 16 16', fill: 'currentColor', aria: { hidden: 'true' }) { path d: PATH }
      end
    end

    # Closes the sidebar groups the reader collapsed (docs.js remembers them), except the one
    # holding this page. Inline, straight after the sidebar, so a closed group never flashes open.
    NAV_SCRIPT = <<~JS
      try { const c = JSON.parse(localStorage.getItem('docs-nav-collapsed') || '[]'); document.querySelectorAll('#docs-sidebar details').forEach((d) => { if (c.includes(d.dataset.docsNavGroup) && !d.querySelector('[aria-current="page"]')) d.open = false }) } catch {}
    JS

    # Applies the remembered light/dark choice before the first paint, so a dark-mode reader never
    # sees a white flash. Inline, so it carries the CSP nonce.
    THEME_SCRIPT = <<~JS
      try { const t = localStorage.getItem('docs-theme'); if (t) document.documentElement.dataset.theme = t } catch {}
    JS

    def head(&)
      super do
        script(nonce: csp_nonce) { safe(THEME_SCRIPT) }
        link rel: 'alternate', type: 'text/markdown', href: "#{@page.url}.md"
        yield if block_given?
      end
    end

    def body(&)
      super do
        a(href: '#content', class: 'skip-link') { 'Skip to content' }
        site_header
        div(class: 'docs-shell') do
          sidebar
          yield
        end
        search_dialog
      end
    end

    private

      def site_header
        header(class: 'docs-header') do
          button(type: 'button', class: 'sidebar-toggle', aria_controls: 'docs-sidebar',
                 aria_expanded: 'false', data: { docs_sidebar_toggle: true }) do
            span(class: 'visually-hidden') { 'Menu' }
          end
          a(href: '/workroom', class: 'brand') do
            img(src: '/images/workroom-app-logo.png', alt: '', width: 28, height: 28)
            span { 'Workroom' }
          end
          a(href: ::WorkroomDocs::BASE_PATH, class: 'brand-docs') { 'Docs' }
          button(type: 'button', class: 'search-button', data: { docs_search_open: true }) do
            span { 'Search the docs' }
            kbd { '⌘K' }
          end
          a(href: '/workroom/download', class: 'download') do
            render Views::Pages::Workroom::DownloadIcon.new
            span { 'Download' }
          end
          # CSS shows the icon for the current theme, so it is right before the script runs.
          button(type: 'button', class: 'icon-button', aria_label: 'Theme: Auto',
                 title: 'Theme: Auto', data: { docs_theme: true }) do
            ThemeIcon::PATHS.each_key { render ThemeIcon.new(it) }
          end
          a(href: 'https://github.com/joelmoss/workroom', class: 'icon-button github',
            aria_label: 'GitHub', title: 'GitHub') { render GitHubMark.new }
        end
      end

      def sidebar
        nav(id: 'docs-sidebar', class: 'docs-sidebar', aria_label: 'Docs') do
          @site.nav.each do |group|
            details(open: true, data: { docs_nav_group: group[:title] }) do
              summary { h2 { group[:title] } }
              ul do
                group[:pages].each do |entry|
                  current = entry[:page] == @page.name
                  li do
                    a(href: ::WorkroomDocs.url(entry[:page]),
                      aria_current: current ? 'page' : nil) { entry[:title] }
                  end
                end
              end
            end
          end
        end
        script(nonce: csp_nonce) { safe(NAV_SCRIPT) }
      end

      def search_dialog
        dialog(class: 'search-dialog', aria_label: 'Search the docs',
               data: { docs_search: true }) do
          form(method: 'dialog', role: 'search') do
            input(type: 'search', id: 'docs-search-input', name: 'q',
                  placeholder: 'Search the docs', autocomplete: 'off',
                  spellcheck: 'false', aria_label: 'Search the docs',
                  aria_controls: 'docs-search-results', data: { docs_search_input: true })
          end
          ul(id: 'docs-search-results', role: 'listbox', data: { docs_search_results: true })
          p(class: 'search-hint') do
            kbd { '↑' }
            kbd { '↓' }
            plain ' to move, '
            kbd { '↵' }
            plain ' to open, '
            kbd { 'esc' }
            plain ' to close'
          end
        end
      end
  end
end
