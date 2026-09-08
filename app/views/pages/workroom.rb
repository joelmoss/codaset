# frozen_string_literal: true

module Views
  class Pages::Workroom < Application
    PAGE_TITLE = 'Workroom — Native macOS development environment'
    PAGE_DESCRIPTION =
      'Workroom is a native macOS IDE with the terminal at its heart. Run agents, servers, ' \
      'tests and reviews across multiple projects and isolated Git or Jujutsu workrooms.'
    SOCIAL_IMAGE_PATH = '/images/workroom-social.png'
    SOCIAL_IMAGE_ALT =
      'The Workroom logo over the Workroom macOS app showing projects, split terminals, a ' \
      'syntax-highlighted diff, pull-request status, and notifications.'

    def theme = 'dark'
    def page_title = PAGE_TITLE

    def social_meta_tags
      page_url = "#{request.base_url}/workroom"
      image_url = "#{request.base_url}#{SOCIAL_IMAGE_PATH}"

      {
        property: {
          'og:site_name' => 'Workroom',
          'og:title' => PAGE_TITLE,
          'og:description' => PAGE_DESCRIPTION,
          'og:type' => 'website',
          'og:url' => page_url,
          'og:image' => image_url,
          'og:image:secure_url' => image_url,
          'og:image:type' => 'image/png',
          'og:image:width' => '1200',
          'og:image:height' => '630',
          'og:image:alt' => SOCIAL_IMAGE_ALT
        },
        name: {
          'twitter:card' => 'summary_large_image',
          'twitter:title' => PAGE_TITLE,
          'twitter:description' => PAGE_DESCRIPTION,
          'twitter:image' => image_url,
          'twitter:image:alt' => SOCIAL_IMAGE_ALT
        }
      }
    end

    FEATURES = [
      'Multiple projects', 'Multiple workrooms', 'Multiple terminals', 'Git/Jujutsu support',
      'Pull, push, and commit', 'Automatic fetch', 'Changeset with diffs',
      'Github PR\'s and CI status', 'Syntax highlighted diffs', 'Terminal scrollback search',
      'File explorer with syntax highlighting', 'Split terminals', 'Persistent layouts',
      'Live activity + notifications', 'Custom run commands with Start, stop, restart',
      'Workroom setup/teardown hooks', 'Quick Terminal', 'Quick workroom & tab switcher',
      'Keyboard shortcuts for everything', '119 full dark/light themes', 'Quick theme switcher'
    ].freeze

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
        feature_list
        about
        download_close
      end

      page_footer
    end

    private

      def broadcast_header
        header class: 'broadcast-header', aria: { label: 'Site header' } do
          div do
            a class: 'brand', href: '#top', aria: { label: 'Workroom home' } do
              render BrandMark.new
              span { 'Workroom' }
            end

            a class: 'header-download',
              href: download_url do
              download_icon
              plain "Download #{latest_version}"
            end
          end
        end
      end

      def hero
        section(class: 'hero', id: 'top', aria: { labelledby: 'hero-title' }) do
          h1(id: 'hero-title', class: 'environment-headline',
             aria: { label: "It's your IDE, Integrated Development Environment; your ADE, " \
                            'Agent Development Environment; your TDE, Terminal Development ' \
                            'Environment; your EDE, Everything Development Environment' }) do
            span(class: 'environment-headline-line', data: { environment_headline: true },
                 aria: { hidden: 'true' }) do
              span(data: { environment_prefix: true }) { "It's your" }
              plain ' '
              span(class: 'environment-acronym', data: { environment_acronym: true }) { 'IDE' }
              plain ' '
              span(class: 'environment-expansion') do
                plain '('
                span(data: { environment_descriptor: true }) { 'Integrated' }
                plain ' Development Environment)'
              end
            end
          end

          div(class: 'hero-copy') do
            div do
              p do
                <<~_
                  A native macOS IDE with the terminal at its heart. Run agents, servers, and tests
                  across multiple projects and isolated workrooms, then review the work without leaving the app.
                _
              end
            end
            div do
              p(class: 'platform-note') { 'macOS 15+ · Apple silicon + Intel' }
            end
          end

          div(class: 'product-broadcast', id: 'product') do
            %w[tl tr bl br].each do |corner|
              span(class: "broadcast-corner broadcast-corner-#{corner}", aria: { hidden: 'true' })
            end

            figure do
              video class: 'proof-video', src: '/images/workroom-demo.mp4',
                    poster: '/images/workroom-app.png', width: '1720', height: '1080',
                    autoplay: true, muted: true, loop: true, playsinline: true,
                    aria: { label: 'Workroom on macOS showing project and workroom ' \
                                   'navigation, split terminal panes, a syntax-highlighted ' \
                                   'diff, changes and pull-request status, and notifications.' }
            end
          end
        end
      end

      def feature_list
        section(class: 'feature-list', aria: { label: 'Key features' }) do
          ul do
            FEATURES.each { |feature| li { feature } }
          end
        end
      end

      def about
        section(class: 'about', aria: { labelledby: 'about-title' }) do
          h2(id: 'about-title') { 'But what is Workroom?' }
          p do
            <<~_
              Workroom is a native macOS IDE with the terminal at its heart. We believe the
              terminal is now the best interface for developers, and that it should be the center
              of your development environment. The terminal is where the magic happens — it's
              where your agents live, your servers and tests run, and where you review and commit
              your code.
            _
          end
          p do
            <<~_
              Workroom also embraces agentic development, where you can have multiple agents
              working on different bugs, chores, or features at the same time, or even on
              different projects. Give each agent its own workroom, with its own terminal and its
              own context, so you can work on multiple projects and branches at the same time
              without losing context. You can even work on multiple projects in a single split
              view.
            _
          end
        end
      end

      def download_close
        section(class: 'download-close', aria: { labelledby: 'download-title' }) do
          div(class: 'close-signal', aria: { hidden: 'true' }) { 8.times { span } }
          div do
            h2(id: 'download-title') { 'Make room for the next task.' }
            p do
              plain "Download #{latest_version}, the latest release candidate, for macOS 15 " \
                    'or later on Apple silicon + Intel.'
            end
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
          p { 'Developed with Style' }
        end
      end

      def latest_version = 'v2.0.0-rc.1'

      def download_url
        version_number = latest_version.delete_prefix('v')

        "https://github.com/joelmoss/workroom/releases/download/#{latest_version}/" \
          "workroom-macos-app_#{version_number}.dmg"
      end

      def download_icon = render DownloadIcon.new
  end
end
