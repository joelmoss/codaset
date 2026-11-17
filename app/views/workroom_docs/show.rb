# frozen_string_literal: true

module Views
  # A docs page: breadcrumbs, title, the rendered Markdown, its page actions and Previous/Next, with
  # "On this page" beside it.
  class WorkroomDocs::Show < Application
    controller_variable :site, :page

    def page_title = "#{@page.title} · Workroom docs"

    def view_template
      main(id: 'content', class: 'docs-content') do
        breadcrumbs
        h1 do
          plain @page.title
          nightly_badge if @page.nightly?
        end
        p(class: 'lede') { @page.description }
        if @page.nightly?
          p(class: 'nightly-note') do
            'This page describes a feature that is only in Nightly builds so far.'
          end
        end
        # A div, not <article>: the classless styles draw an <article> as a card.
        div(class: 'prose') { safe(@page.html) }
        page_footer
        pager
      end
      on_this_page
    end

    private

      # The same badge the page's own Nightly headings get (WorkroomDocs::Page#badge).
      def nightly_badge
        a(class: 'nightly-badge', href: ::WorkroomDocs::NIGHTLY_URL) do
          span { 'Nightly' }
          span(class: 'nightly-tip', role: 'tooltip') { ::WorkroomDocs::NIGHTLY_TIP }
        end
      end

      def breadcrumbs
        group = @site.entry(@page.name)&.fetch(:group)
        nav(class: 'breadcrumbs', aria_label: 'Breadcrumbs') do
          a(href: ::WorkroomDocs::BASE_PATH) { 'Docs' }
          span(aria_hidden: 'true') { '/' }
          span { group } if group
        end
      end

      def page_footer
        footer(class: 'page-actions') do
          if (updated = @page.last_updated)
            p do
              plain 'Last updated '
              time(datetime: updated.iso8601) { updated.strftime('%-d %B %Y') }
            end
          end
          div do
            button(type: 'button', data: { as: 'link', docs_copy_page: "#{@page.url}.md" }) do
              'Copy page'
            end
            a(href: "#{@page.url}.md") { 'View as Markdown' }
            a(href: @page.edit_url) { 'Edit on GitHub' }
          end
        end
      end

      def pager
        previous_entry = @site.previous_entry(@page.name)
        next_entry = @site.next_entry(@page.name)
        nav(class: 'pager', aria_label: 'Previous and next') do
          pager_link(previous_entry, 'Previous', 'previous')
          pager_link(next_entry, 'Next', 'next')
        end
      end

      def pager_link(entry, label, rel)
        return span if entry.nil?

        a(href: ::WorkroomDocs.url(entry[:page]), rel:) do
          small { label }
          span { entry[:title] }
        end
      end

      def on_this_page
        return if @page.toc.empty?

        aside(class: 'docs-toc', aria_label: 'On this page') do
          h2 { 'On this page' }
          ul do
            @page.toc.each do |heading|
              li(class: "level-#{heading[:level]}") do
                a(href: "##{heading[:id]}") { heading[:text] }
              end
            end
          end
        end
      end
  end
end
