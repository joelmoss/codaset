# frozen_string_literal: true

module Views
  class Pages::Workroom < Application
    PAGE_TITLE = 'Workroom — Native macOS development environment'
    PAGE_DESCRIPTION =
      'Workroom is a native macOS IDE with the terminal at its heart. Run agents, servers, ' \
      'tests and reviews across multiple projects and isolated Git workrooms, on your Mac or a ' \
      'remote machine.'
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

    # The full-app screenshot doubles as every feature cue: `shot:` names a `.feature-shot-*`
    # class in the stylesheet, which windows onto one part of the image
    # (`workroom-features.png`, the pre-v3 screenshot the crops were measured on; the hero
    # video's poster is a frame of the v3 cut). The geometry can't ride along in a style
    # attribute: the CSP has no 'unsafe-inline'.

    # Six highlighted features, one row each. `cue` is either a crop of the app shot
    # (`shot:` — the cue's name), its own image (`asset:`), or, for features the current
    # screenshot cannot show, a small typeset mock of the UI (`mock:`).
    HIGHLIGHTS = [
      {
        title: 'Workrooms on any machine',
        body: 'Run a workroom on your Mac, in a Docker or Apple container, on a boxd or exe.dev ' \
              'cloud machine, or on an SSH server you already have. Terminals, the Run command, ' \
              'changes and history work as they do locally, and sessions survive a quit, a ' \
              'sleep or a dropped network.',
        cue: { mock: ['Where should it run?', '● This Mac   ○ Docker   ○ Container',
                      '○ boxd   ○ exe.dev   ○ SSH server', '[ Create Workroom ]'],
               label: 'The New Workroom sheet, choosing where the workroom runs.' }
      },
      {
        title: 'Terminals that outlive the app',
        body: 'Quit, reopen, and your shells are still running: same directory, same ' \
              'scrollback, same agent mid-conversation. A session left without a tab waits in ' \
              'the background — bring it back into any tab, or stop it.',
        cue: { mock: ['▸ 2 detached terminals', 'claude · ~/workrooms/session-login',
                      'vite   · ~/workrooms/rate-limiting',
                      '[ Active tab ]  [ New tab ]  [ Stop ]'],
               label: 'The detached-terminals list, offering to reattach a background session.' }
      },
      {
        title: 'A terminal that explains its own failures',
        body: 'When a command fails, get a plain-language reason and one suggested fix — ' \
              'handed to you to review, never run behind your back. Risky commands are ' \
              'flagged; obvious secrets never reach the agent.',
        cue: { mock: ['✕ exit 1 · bundle exec rspec',
                      'Gemfile.lock moved but the gem was never',
                      'installed in this workroom.',
                      '→ bundle install    [ Insert ]  [ Investigate ]'],
               label: 'A failed command with a one-line diagnosis and a suggested fix.' }
      },
      {
        title: 'Agent usage and burn rate, always visible',
        body: 'Remaining quota, spend rate and reset time sit in the terminal footer. You find ' \
              "out you're running low while you can still plan around it.",
        cue: { asset: '/images/workroom-agent-usage.png', width: 646, height: 370,
               label: "The terminal footer showing the agent's remaining five-hour and weekly " \
                      'quota with its current pace.' }
      },
      {
        title: 'Real parallel working copies',
        body: 'Every workroom is a separate copy of your project on disk with its own branch. ' \
              'No stashing, no switching, nothing to tidy up first.',
        cue: { shot: 'sidebar',
               label: 'The sidebar: two projects, each expanded into its workrooms.' }
      },
      {
        title: 'Split anything against anything',
        body: 'Drag a workroom from the sidebar and drop it beside another to share the ' \
              "window — they needn't be the same project. Splits nest, each pane keeps its own " \
              'tabs and toolbar, and terminals split again inside any of them.',
        cue: { shot: 'workroom-tabs',
               label: 'Two workrooms open side by side in one window.' }
      }
    ].freeze

    # The tail: same features, one line each, with a thumbnail-sized cue. Crop rects here are
    # cut to the thumbnail's own aspect so every thumbnail is the same height.
    ALSO = [
      { title: 'Switch by what you were just doing',
        body: '⌥Tab for workrooms, ⌃Tab for panes, in recency order.',
        cue: { mock: ['session-login ‹ …', 'docs-site · tok…'], label: 'The workroom switcher.' } },
      { title: 'Know when an agent needs you',
        body: 'Claude Code and Codex show their state on every tab, and alert you when one waits.',
        cue: { shot: 'terminal-tabs', label: 'A terminal tab strip.' } },
      { title: 'Notifications you can act on',
        body: 'Unread counts on the tab, project, Dock and menu bar.',
        cue: { shot: 'notifications', label: 'The notifications panel.' } },
      { title: 'Review the work in the app',
        body: 'Changes, history, commit detail, unified or side-by-side diffs.',
        cue: { shot: 'diff', label: 'A syntax-highlighted diff.' } },
      { title: 'Commit and sync without leaving',
        body: 'Commit from the changes panel; ahead and behind at a glance.',
        cue: { mock: ['↑1 ↓0 feature/…', '[ Commit ]'], label: 'The commit control.' } },
      { title: 'Pull requests and CI',
        body: 'Open, review, merge — merge, squash or rebase.',
        cue: { shot: 'pull-request', label: 'Reviewers and CI checks on a pull request.' } },
      { title: 'Read files without leaving',
        body: 'Syntax highlighting, Markdown preview, in-file find.',
        cue: { mock: ['app/models/user…', 'README.md · pre…'], label: 'The file explorer.' } },
      { title: 'A Run command per project',
        body: 'Launch it into its own tab, see how it exited.',
        cue: { shot: 'run', label: 'A dev server running in a terminal.' } },
      { title: 'Setup and teardown that run themselves',
        body: 'New workrooms prepare themselves, step by step, each with its own log.',
        cue: { mock: ['✓ bundle install', '▸ yarn install …'],
               label: 'The setup progress view.' } },
      { title: 'Themes worth switching for',
        body: '58 families, ~120 variants, light and dark each.',
        cue: { mock: ['■ Tokyo Night', '□ Solarized Lig…'], label: 'The theme picker.' } },
      { title: 'A quick terminal, anywhere',
        body: '⌥§ slides in a shell, with tabs and splits; move it into a workroom.',
        cue: { mock: ['⌥§ · quick terminal', '~ %'], label: 'The quick terminal.' } },
      { title: 'Keyboard-first, and it teaches you',
        body: '⌘1–⌘9, ⌘T, ⌘B, and a global ⌘§ to show Workroom from anywhere.',
        cue: { mock: ['⌘T new terminal', '⌘§ show Workroom'], label: 'The shortcut reference.' } }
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
        philosophy
        feature_detail
        also_in_the_box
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

            a(class: 'header-docs', href: ::WorkroomDocs::BASE_PATH) { 'Docs' }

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
                  across multiple projects and isolated workrooms, on your Mac or a remote machine, then review the work without leaving the app.
                _
              end
            end
            div do
              p(class: 'platform-note') { 'macOS 15+ · Apple silicon' }
            end
          end

          div(class: 'product-broadcast', id: 'product') do
            %w[tl tr bl br].each do |corner|
              span(class: "broadcast-corner broadcast-corner-#{corner}", aria: { hidden: 'true' })
            end

            figure do
              # AV1 first (under half the H.264 size at the same quality); browsers that can't
              # decode it, like Safari without an AV1 decoder, fall through to H.264.
              video class: 'proof-video',
                    poster: '/images/workroom-app.png', width: '1720', height: '1080',
                    autoplay: true, muted: true, loop: true, playsinline: true,
                    aria: { label: 'Workroom on macOS: workrooms side by side with Claude ' \
                                   'Code and a dev server, a new workroom created on a cloud ' \
                                   'machine, an alert when an agent needs you, a side-by-side ' \
                                   'diff with pull-request checks and merge options, and the ' \
                                   'dev server back with one key after a relaunch.' } do
                source src: '/images/workroom-demo.av1.mp4',
                       type: 'video/mp4; codecs="av01.0.08M.08"'
                source src: '/images/workroom-demo.mp4', type: 'video/mp4'
              end
            end
          end
        end
      end

      def philosophy
        section(class: 'philosophy', aria: { labelledby: 'philosophy-title' }) do
          h2(id: 'philosophy-title') { 'Workroom Philosophy' }
          p do
            <<~_
              We believe that the terminal is the current and future home of software development.
              Build your app, deploy to production, execute a command, run tests — these are all
              tasks that have always been in the terminal.
            _
          end
          p do
            <<~_
              We now do even more than ever before in the terminal — none more so than running AI
              agents. In fact, we often have several agent sessions side-by-side. And we even do
              that across several projects at the same time. Building software now revolves around
              the terminal.
            _
          end
          p { 'And so does Workroom.' }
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

      def feature_detail
        section(class: 'feature-detail', aria: { labelledby: 'feature-detail-title' }) do
          div(class: 'feature-detail-inner') do
            h2(id: 'feature-detail-title', class: 'feature-detail-eyebrow') { 'What you get' }

            HIGHLIGHTS.each_with_index do |feature, index|
              div(class: 'feature-row') do
                div do
                  # `format` is Phlex's own method (it returns :html), so Kernel#format is
                  # shadowed here — pad by hand.
                  p(class: 'feature-index') do
                    "#{(index + 1).to_s.rjust(2, '0')} / #{total_features}"
                  end
                  h3 { feature[:title] }
                  p { feature[:body] }
                end
                div(class: 'feature-cue') { cue(feature[:cue]) }
              end
            end
          end
        end
      end

      def also_in_the_box
        section(class: 'also', aria: { labelledby: 'also-title' }) do
          div(class: 'also-inner') do
            div(class: 'also-head') do
              h2(id: 'also-title') { 'Also in the box' }
              p { "#{ALSO.length} more" }
            end

            ul(class: 'also-grid') do
              ALSO.each do |feature|
                li(class: 'also-item') do
                  cue(feature[:cue])
                  div do
                    h3 { feature[:title] }
                    p { feature[:body] }
                  end
                end
              end
            end
          end
        end
      end

      # A cue is a crop of the app screenshot, its own image, or a typeset mock of the UI. All
      # three are `role="img"` with a label, since the cue carries meaning the copy doesn't.
      def cue(spec)
        if spec[:mock]
          span(class: 'feature-mock', role: 'img', aria: { label: spec[:label] }) do
            spec[:mock].each { |line| span { line } }
          end
        elsif spec[:asset]
          # Render nothing when the file isn't in place — an empty cue collapses the row to one
          # column, which reads as a plain text row rather than a hole where an image failed.
          return if !Rails.public_path.join(spec[:asset].delete_prefix('/')).exist?

          # An `img` rather than a background: its own asset keeps its natural aspect ratio, and
          # a re-capture at another size needs no CSS change.
          img(class: 'feature-shot-asset', src: spec[:asset], alt: spec[:label],
              width: spec[:width], height: spec[:height], loading: 'lazy', decoding: 'async')
        else
          span(class: "feature-shot feature-shot-#{spec[:shot]}", role: 'img',
               aria: { label: spec[:label] })
        end
      end

      def total_features = HIGHLIGHTS.length + ALSO.length

      def download_close
        section(class: 'download-close', aria: { labelledby: 'download-title' }) do
          div(class: 'close-signal', aria: { hidden: 'true' }) { 8.times { span } }
          div do
            h2(id: 'download-title') { 'Make room for the next task.' }
            p do
              plain "Download #{latest_version}, the latest #{release_kind}, for macOS 15 " \
                    'or later on Apple silicon.'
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
          # Wrapper so the footer's two grid columns stay two: the credit and the links share
          # the left one.
          div do
            div(class: 'codaset-credit') { span { 'Workroom by Codaset' } }
            a(href: ::WorkroomDocs::BASE_PATH) { 'Docs' }
            a(href: WorkroomRelease::REPO_URL) { 'GitHub' }
            a(href: "#{WorkroomRelease::REPO_URL}/releases") { 'Changelog' }
          end
          p { 'Developed with Style' }
        end
      end

      def release = @release ||= WorkroomRelease.latest

      def latest_version = release[:version]

      # We offer prereleases as well as GA (see WorkroomRelease::OFFERED_CHANNELS), so the copy
      # can't assert either one. The feed states the channel outright, which beats inferring it
      # from a semver suffix: `pre` is what makes a build a prerelease, not the version string.
      def release_kind = release[:channel] ? 'prerelease' : 'release'

      def download_url = release[:download_url]

      def download_icon = render DownloadIcon.new
  end
end
