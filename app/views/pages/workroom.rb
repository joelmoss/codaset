# frozen_string_literal: true

module Views
  class Pages::Workroom < Application
    def theme = 'dark'
    def page_title = 'Workroom — Every task gets its own room'

    CHANNELS = [
      { color: 'yellow', id: 'workrooms', title: 'Parallel workrooms',
        copy: 'Each task gets a real directory with its own branch or bookmark, without ' \
              'copying repository history or asking you to stash your current work.',
        items: ['Git worktrees', 'Jujutsu workspaces', 'Setup and teardown hooks'],
        href: '#mechanism', link_text: 'See the mechanism' },
      { color: 'cyan', id: 'splits', title: 'Terminal + workroom splits',
        copy: 'Arrange multiple workrooms side by side, then split each workroom into the ' \
              'terminal or content panes the task needs.',
        items: ['Embedded Ghostty terminals', 'Session-scoped terminal continuity',
                'Keyboard-first navigation'],
        href: '#feature-hold', link_text: 'Inspect the split' },
      { color: 'green', id: 'review', title: 'Diffs, VCS + files',
        copy: 'Read changes in context with native Git and Jujutsu state, syntax-highlighted ' \
              'diffs, project files, pull requests, CI and notifications.',
        items: ['Unified or side-by-side diffs', 'History and changesets',
                'Syntax-highlighted file viewer'],
        href: '#files', link_text: 'Review the signal' }
    ].freeze

    FEATURES = %i[workrooms splits diffs files].freeze

    # Phlex renders block content with the block's original lexical `self`, not the tag it's
    # nested in, so an HTML view can't call SVG-only elements (`path`, `circle`) from inside an
    # inline `svg { }` block. These small `Phlex::SVG` components sidestep that by defining
    # `view_template` directly on an SVG-rendering class, then get embedded with `render`.
    class BrandMark < Phlex::SVG
      def view_template
        svg(class: 'brand-mark', viewBox: '0 0 36 36', role: 'img',
            aria: { label: 'Workroom square mark' }) do
          path d: 'M2 2h9v9H2zM14 2h8v9h-8zM25 2h9v9h-9zM2 14h9v8H2zM25 14h9v8h-9zM2 25h9v9H2' \
                  'zM14 25h8v9h-8zM25 25h9v9h-9z'
        end
      end
    end

    class BranchLines < Phlex::SVG
      def view_template
        svg(viewBox: '0 0 680 260', aria: { hidden: 'true' }) do
          path class: 'line line-white', d: 'M28 130h102'
          path class: 'line line-cyan', d: 'M130 130v-78h110'
          path class: 'line line-green', d: 'M130 130h110'
          path class: 'line line-yellow', d: 'M130 130v78h110'
          circle cx: '130', cy: '130', r: '8'
        end
      end
    end

    class DownloadIcon < Phlex::SVG
      def view_template
        svg(viewBox: '0 0 24 24', aria: { hidden: 'true' }) do
          path d: 'M11 3h2v10l3.5-3.5 1.4 1.4-5.9 5.9-5.9-5.9 1.4-1.4L11 13V3Zm-6 15h14v3H5v-3Z'
        end
      end
    end

    def view_template
      a(class: 'skip-link', href: '#main') { 'Skip to content' }

      broadcast_header

      main(id: 'main') do
        hero
        ticker
        channel_grid
        mechanism
        feature_hold
        file_signal
        download_close
      end

      page_footer
    end

    private

      def broadcast_header
        header(class: 'broadcast-header', aria: { label: 'Site header' }) do
          a(class: 'brand', href: '#top', aria: { label: 'Workroom home' }) do
            render BrandMark.new
            span { 'Workroom' }
          end

          a(class: 'header-download',
            href: 'https://github.com/joelmoss/workroom/releases/latest') do
            'Download'
          end
        end
      end

      def hero
        section(class: 'hero', id: 'top', aria: { labelledby: 'hero-title' }) do
          div(class: 'hero-copy') do
            h1(id: 'hero-title') { 'Every task gets its own room.' }
            p do
              <<~_
                A native Mac development environment for parallel agentic work. Give each task an
                isolated Git worktree or Jujutsu workspace, then run, inspect, and review it in one place.
              _
            end
            div(class: 'hero-actions') do
              a(class: 'button button-primary', href: download_url) do
                download_icon
                plain 'Download for Mac'
              end
            end
            p(class: 'platform-note') { 'macOS 15+ · Apple silicon' }
          end

          div(class: 'product-broadcast', id: 'product') do
            div(class: 'proof-header', aria: { hidden: 'true' }) do
              span { 'Product preview' }
              span { 'Native macOS' }
            end
            figure do
              img src: '/images/workroom-app.png', width: '2048', height: '1209',
                  alt: 'Workroom on macOS showing project and workroom navigation, split ' \
                       'terminal panes, a syntax-highlighted diff, changes and pull-request ' \
                       'status, and notifications.'
              figcaption(id: 'proof-caption') do
                'Active: parallel workrooms, terminals, diffs and review stay visible together.'
              end
            end
          end
        end
      end

      def ticker
        div(class: 'ticker', role: 'note', aria: { label: 'Product facts' }) do
          span(class: 'ticker-caret', aria: { hidden: 'true' })
          p { 'Native macOS · Git + Jujutsu · terminal-first' }
          span(class: 'ticker-caret', aria: { hidden: 'true' })
        end
      end

      def channel_grid
        section(class: 'channel-grid', aria: { label: 'Workroom capabilities' }) do
          CHANNELS.each { |channel| channel_card(channel) }
        end
      end

      def channel_card(channel)
        article(class: "channel channel-#{channel[:color]}", id: channel[:id]) do
          header { h2 { channel[:title] } }
          p { channel[:copy] }
          ul { channel[:items].each { |item| li { item } } }
          a(href: channel[:href]) do
            plain "#{channel[:link_text]} "
            span(aria: { hidden: 'true' }) { '>>' }
          end
        end
      end

      def mechanism
        section(class: 'mechanism', id: 'mechanism', aria: { labelledby: 'mechanism-title' }) do
          div(class: 'section-bar') do
            h2(id: 'mechanism-title') { 'One repository. Separate working worlds.' }
          end

          div(class: 'mechanism-layout') do
            branch_diagram
            mechanism_copy
          end
        end
      end

      def branch_diagram
        div(class: 'branch-diagram',
            aria: { label: 'Diagram showing one repository branching into three isolated ' \
                           'workrooms' }) do
          div(class: 'repo-node') do
            span { 'ROOT' }
            strong { 'acme-app' }
          end
          render BranchLines.new
          div(class: 'branch branch-one') do
            span { 'WORKROOM' }
            strong { 'session-login' }
            small { 'feature/login' }
          end
          div(class: 'branch branch-two') do
            span { 'WORKROOM' }
            strong { 'rate-limiting' }
            small { 'fix/rate-limit' }
          end
          div(class: 'branch branch-three') do
            span { 'WORKROOM' }
            strong { 'docs-update' }
            small { 'docs/update' }
          end
        end
      end

      def mechanism_copy
        div(class: 'mechanism-copy') do
          p do
            <<~_
              Workrooms share repository history, not working directories. That is the difference
              between parallel work that is merely open and parallel work that is actually isolated.
            _
          end
          dl do
            div do
              dt { 'Git' }
              dd { 'One worktree and branch per task' }
            end
            div do
              dt { 'Jujutsu' }
              dd { 'One workspace and bookmark per task' }
            end
            div do
              dt { 'Disk' }
              dd { 'Real directories under your workroom root' }
            end
          end
          details do
            summary { 'What survives an app restart?' }
            p do
              <<~_
                Your workroom directories and repository state remain on disk. Terminal sessions and
                their running processes are not restored when Workroom relaunches.
              _
            end
          end
        end
      end

      def feature_hold
        section(class: 'feature-hold', id: 'feature-hold', aria: { labelledby: 'feature-title' }) do
          div(class: 'section-bar section-bar-cyan') do
            h2(id: 'feature-title') { 'One room. Every view you need.' }
          end

          div(class: 'hold-controls', role: 'group',
              aria: { label: 'Choose a product capability' }) do
            FEATURES.each_with_index do |feature, index|
              button(type: 'button', data: { feature: feature },
                     aria: { pressed: index.zero?.to_s }) do
                feature.to_s.capitalize
              end
            end
          end

          div(class: 'hold-stage') do
            div(class: 'hold-visual', aria: { hidden: 'true' }) { feature_mosaics }
            div(class: 'hold-copy', aria: { live: 'polite' }) do
              h3(id: 'feature-heading') { 'Parallel workrooms' }
              p(id: 'feature-copy') do
                'Open several isolated tasks at once and keep their project, branch, terminals ' \
                  'and status visibly separate.'
              end
            end
          end
        end
      end

      def feature_mosaics
        div(class: 'mosaic mosaic-workrooms is-active', data: { mosaic: 'workrooms' }) do
          6.times { span }
        end
        div(class: 'mosaic mosaic-splits', data: { mosaic: 'splits' }) do
          4.times { span }
        end
        div(class: 'mosaic mosaic-diffs', data: { mosaic: 'diffs' }) do
          6.times { i }
        end
        div(class: 'mosaic mosaic-files', data: { mosaic: 'files' }) do
          5.times { b }
        end
      end

      def file_signal
        section(class: 'file-signal', id: 'files', aria: { labelledby: 'files-title' }) do
          div(class: 'file-copy') do
            h2(id: 'files-title') { 'Read the work without leaving the room.' }
            p do
              <<~_
                Browse the tree, open a syntax-highlighted file, inspect the working copy, compare a
                changeset, and follow pull-request and CI state from the same workroom.
              _
            end
          end
          file_demo
        end
      end

      def file_demo
        div(class: 'file-demo', aria: { label: 'Illustrative file and diff viewer layout' }) do
          div(class: 'demo-label') { 'ILLUSTRATIVE LAYOUT / FILE + DIFF' }
          div(class: 'file-tree', aria: { hidden: 'true' }) do
            span(class: 'selected') { 'Views/' }
            span { 'ProjectSidebar.swift' }
            span { 'DiffViewer.swift' }
            span { 'TerminalTabStrip.swift' }
            span { 'Core/' }
            span { 'ThemeTokens.swift' }
          end
          div(class: 'diff-code', aria: { hidden: 'true' }) do
            span(class: 'context') { '  let room = workroom' }
            span(class: 'remove') { '- terminal.restore()' }
            span(class: 'add') { '+ terminal.startSession()' }
            span(class: 'context') { '  review(changeset)' }
            span(class: 'add') { '+ show(fileViewer)' }
          end
          div(class: 'diff-key', aria: { hidden: 'true' }) do
            span { '− removed' }
            span { '+ added' }
          end
        end
      end

      def download_close
        section(class: 'download-close', aria: { labelledby: 'download-title' }) do
          div(class: 'close-signal', aria: { hidden: 'true' }) { 8.times { span } }
          div do
            h2(id: 'download-title') { 'Make room for the next task.' }
            p { 'Download Workroom for macOS 15 or later on Apple silicon.' }
          end
          a(class: 'button button-primary button-large', href: download_url) do
            download_icon
            plain 'Download for Mac'
          end
        end
      end

      def page_footer
        footer do
          div(class: 'codaset-credit') { span { 'Workroom by Codaset' } }
          p { 'Terminal sessions are not restored across app restarts.' }
        end
      end

      def download_url = 'https://github.com/joelmoss/workroom/releases/latest'

      def download_icon = render DownloadIcon.new
  end
end
