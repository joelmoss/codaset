# frozen_string_literal: true

module Views
  # The Workroom landing page at /workroom. Codaset's style (DESIGN.md): tokens and classless
  # elements, light and dark, branded with Workroom's square logo and `--workroom-yellow`, which is
  # only ever a fill. It follows the OS colour scheme, or the choice a reader made in the docs.
  class Pages::Workroom < Application
    PAGE_TITLE = 'Workroom — open source development environment and terminal multiplexer'
    PAGE_DESCRIPTION =
      'Workroom is an open source development environment and terminal multiplexer for the ' \
      "modern software builder. Fast, native, feature-rich, and persistent - it's designed " \
      'to be the beating heart of all the software you create. Free and open source.'
    SOCIAL_IMAGE_PATH = '/images/workroom-social.png'
    SOCIAL_IMAGE_ALT =
      'Workroom: an open source development environment and terminal multiplexer, beside a ' \
      'capture of two projects open side by side, a dev server running in one and Claude Code ' \
      'in the other.'

    def page_title = PAGE_TITLE

    # The docs' header links here, so a light/dark choice made there carries over. No toggle of
    # its own: a landing page follows the OS.
    def head_script = Layouts::Docs::THEME_SCRIPT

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

    # The terminal daemon, workroomd, and the machines it runs on: the band's lead, drawn as a
    # map rather than told. Every fact is from the docs (remote/overview, remote/reconnecting,
    # app/terminals-and-tabs); the session names are examples of what runs in them.
    DAEMON_HOSTS = [
      { name: 'This Mac', note: 'Right here', sessions: %w[claude bin/dev] },
      { name: 'A container', note: 'Also on this Mac', sessions: %w[codex] },
      { name: 'A cloud machine', note: 'Spun up for you', sessions: ['claude', 'npm run dev'] },
      { name: 'Your own server', note: 'One you already use', sessions: %w[bin/test] }
    ].freeze

    DAEMON_SURVIVES = [
      { title: 'Quit and come back',
        body: 'Every terminal picks up where it left off.' },
      { title: 'Close the lid',
        body: 'Work on another machine carries on, and reconnects by itself when you are back.' },
      { title: 'Change Wi-Fi',
        body: 'Your terminals stay connected, or reconnect straight away.' },
      { title: 'Switch Macs',
        body: 'Leave something running on another machine, and pick it up from a different Mac.' }
    ].freeze

    # The agent-usage pseudo UI: each meter's window (minutes), and its usage and time to reset at
    # the start and end of the scroll. Pace is the share of the window gone, so the end values
    # are the capture it stands in for: 94% used against 89% pace, 26% against 39%.
    USAGE_METERS = [
      { key: 'session', title: 'Session', short: '5h', window: 300, used: [40, 94],
        reset: [120, 33] },
      { key: 'weekly', title: 'Weekly', short: 'wk', window: 10_080, used: [5, 26],
        reset: [6600, 6120] }
    ].freeze

    # The highlighted features, one row each. `cue` is a typeset mock of terminal output
    # (`mock:`) or a pseudo UI of a project's workrooms (`workrooms:`) or the agent's usage
    # (`usage:`); the one with `splits:` is the scroll-driven illustration instead.
    HIGHLIGHTS = [
      {
        title: 'When a command fails, it tells you why',
        body: 'You get a plain explanation and a fix to try. Nothing runs until you say so, ' \
              'risky commands are flagged, and anything that looks like a password stays out ' \
              "of the agent's sight.",
        cue: { mock: ['✕ exit 1 · bundle exec rspec'],
               reason: 'Gemfile.lock moved but the gem was never installed in this workroom.',
               fix: 'bundle install', actions: %w[Insert Investigate],
               label: 'A failed command with a one-line diagnosis and a suggested fix.' }
      },
      {
        title: 'See how much agent time you have left',
        body: 'What is left of your agent allowance, and when it resets, sits at the foot of ' \
              "the terminal, so you find out you're running low while you can still plan " \
              'around it.',
        cue: { usage: { agent: 'Claude', meters: USAGE_METERS },
               label: "The agent's usage above the terminal footer: 94% of this session used, " \
                      '5% ahead of pace, and 26% of the week, 13% in reserve.' }
      },
      {
        title: 'A fresh copy for every task',
        body: 'Each workroom is its own copy of your project, so starting something new never ' \
              'means stashing, switching branches or tidying up first.',
        cue: { workrooms: { project: 'acme-app', root: 'main',
                            rows: [%w[session-login workroom/session-login],
                                   %w[rate-limiting workroom/rate-limiting],
                                   %w[fix-flaky-test workroom/fix-flaky-test]],
                            focus: 'session-login',
                            added: %w[add-dark-mode workroom/add-dark-mode] },
               label: "A project's workrooms: your own checkout on main, then three workrooms, " \
                      'each its own copy on its own branch.' },
        band: true
      },
      {
        title: 'Side by side, any way you like',
        body: 'Drag workrooms next to each other, even from different projects, then split ' \
              "each one's terminals right or down. Every workroom keeps its own splits and tabs.",
        band: true, splits: true
      }
    ].freeze

    # The splits illustration: workrooms (labelled frames) and their terminals (panes), built
    # up one step at a time as the reader scrolls. `on` names the slots a step adds; `focus` is
    # the pane that takes the yellow. The page renders the last step, so without JavaScript, or
    # with reduced motion, the reader sees the finished layout, still.
    # What each splits pane is running: one line, so the finished window reads as real work (an
    # agent, a server, tests) rather than empty boxes. The rest of the pane stays skeletal.
    SPLIT_COMMANDS = {
      't1' => 'claude', 't2' => 'bin/dev', 't3' => 'codex', 't4' => 'npm run dev',
      't5' => 'bin/test', 't6' => 'git log', 't7' => 'npm test'
    }.freeze

    SPLIT_STEPS = [
      { on: %w[w1 w1-left t1], focus: 't1', caption: 'One workroom, one terminal.' },
      { on: %w[t2], focus: 't2', caption: 'Split its terminal right.' },
      { on: %w[w2 w2-top t3], focus: 't3',
        caption: 'Drag in another workroom, even from a different project.' },
      { on: %w[w2-bottom t4], focus: 't4', caption: 'Split its terminal down.' },
      { on: %w[t6], focus: 't6', caption: 'And split that one right.' },
      { on: %w[t5], focus: 't5', caption: 'Each workroom keeps its own splits.' },
      { on: %w[t7], focus: 't7', caption: 'And on, and on…' }
    ].freeze

    # The tail: the extras that change a decision, one line each, in three groups. No thumbnails:
    # at list size the crops and mock-ups were too small to read.
    ALSO = [
      { group: 'Review and ship',
        items: [
          { title: 'See what changed',
            body: 'Browse the changes and the history, and compare versions side by side.' },
          { title: 'Pull requests and checks',
            body: 'Open, review and merge them, and keep an eye on their checks.' }
        ] },
      { group: 'Keep up with your agents',
        items: [
          { title: 'Know when an agent needs you',
            body: 'Claude Code and Codex show what they are doing on every tab, and let you know ' \
                  'when one is waiting.' },
          { title: 'Notifications you can act on',
            body: 'Unread counts on the tab, the project, the Dock and the menu bar.' }
        ] },
      { group: 'Run the project',
        items: [
          { title: 'One key to run your project',
            body: 'Start your dev server in its own tab, and see how it ended.' },
          { title: 'New workrooms set themselves up',
            body: 'Your install steps run on their own, each with its own log.' }
        ] }
    ].freeze

    # Phlex renders block content with the block's original lexical `self`, not the tag it's
    # nested in, so an HTML view can't call SVG-only elements (`path`) from inside an inline
    # `svg { }` block. A small `Phlex::SVG` component sidesteps that by defining `view_template`
    # directly on an SVG-rendering class, then gets embedded with `render`.
    class DownloadIcon < Phlex::SVG
      def view_template
        svg(viewBox: '0 0 24 24', aria: { hidden: 'true' }) do
          path d: 'M11 3h2v10l3.5-3.5 1.4 1.4-5.9 5.9-5.9-5.9 1.4-1.4L11 13V3Zm-6 15h14v3H5v-3Z'
        end
      end
    end

    # The video's pause and play marks. The button holds both; CSS shows the one for its state.
    class VideoStateIcon < Phlex::SVG
      PATHS = { pause: 'M7 5h3.5v14H7zM13.5 5H17v14h-3.5z', play: 'M8 5.5v13l11-6.5z' }.freeze

      def initialize(name) = @name = name

      def view_template
        svg(viewBox: '0 0 24 24', class: "icon-#{@name}", aria: { hidden: 'true' }) do
          path d: PATHS.fetch(@name)
        end
      end
    end

    def view_template
      a(class: 'skip-link', href: '#main') { 'Skip to content' }

      site_header

      main(id: 'main') do
        hero
        definition
        feature_detail
        also_in_the_box
        download_close
      end

      page_footer
    end

    private

      def site_header
        header(class: 'site-header') do
          div do
            a(class: 'brand', href: '#top') do
              img(src: '/images/workroom-app-logo.png', alt: '', width: 28, height: 28)
              span { 'Workroom' }
            end
            nav(aria: { label: 'Workroom' }) do
              a(href: ::WorkroomDocs::BASE_PATH) { 'Docs' }
              a(href: "#{WorkroomRelease::REPO_URL}/releases") { 'Changelog' }
            end
            a(class: 'icon-link', href: WorkroomRelease::REPO_URL, aria: { label: 'GitHub' },
              title: 'GitHub') { render Layouts::Docs::GitHubMark.new }
            a(class: 'download', href: download_url) do
              download_icon
              plain 'Download'
              span(class: 'download-version') { " #{latest_version}" }
            end
          end
        end
      end

      def hero
        section(class: 'hero', id: 'top', aria: { labelledby: 'hero-title' }) do
          h1(id: 'hero-title', class: 'environment-headline',
             aria: { label: 'It’s your IDE, Integrated Development Environment; your ADE, ' \
                            'Agent Development Environment; your TDE, Terminal Development ' \
                            'Environment; your EDE, Everything Development Environment' }) do
            span(class: 'environment-headline-line', data: { environment_headline: true },
                 aria: { hidden: 'true' }) do
              span { 'It’s your' }
              plain ' '
              span(class: 'environment-acronym', data: { environment_acronym: true }) { 'IDE' }
              span(class: 'environment-expansion') do
                span(data: { environment_descriptor: true }) { 'Integrated' }
                plain ' Development Environment'
              end
            end
          end

          p(class: 'lead') do
            <<~TEXT.squish
              Workroom is an open source development environment and terminal multiplexer for the
              modern software builder. Fast, native, feature-rich, and persistent - it's designed
              to be the beating heart of all the software you create.
            TEXT
          end

          div(class: 'hero-actions') do
            download_button
            a(href: ::WorkroomDocs::BASE_PATH, data: { variant_button: true, variant: 'quiet' }) do
              'Read the docs'
            end
          end
          # What a visitor must check before downloading, at full size by the button; the
          # details that change no decision go quieter underneath.
          p(class: 'platform-note') do
            span(class: 'requirements') { 'For Macs with Apple silicon, on macOS 15 or later.' }
            plain " Version #{version_number}. Free and "
            a(href: WorkroomRelease::REPO_URL) { 'open source' }
            plain '.'
          end

          figure(class: 'product-shot', id: 'product') do
            # The capture's wallpaper margin is trimmed in CSS, so more of the width is the app.
            div(class: 'proof-frame') do
              video class: 'proof-video',
                    poster: '/images/workroom-app.png', width: '1720', height: '1080',
                    autoplay: true, muted: true, loop: true, playsinline: true,
                    aria: { label: 'Workroom on macOS: workrooms side by side with Claude ' \
                                   'Code and a dev server, a new workroom created on a cloud ' \
                                   'machine, an alert when an agent needs you, a side-by-side ' \
                                   'diff with pull-request checks and merge options, and the ' \
                                   'dev server back with one key after a relaunch.' } do
                # AV1 first (under half the H.264 size at the same quality); browsers that
                # can't decode it, like Safari without an AV1 decoder, fall through to H.264.
                source src: '/images/workroom-demo.av1.mp4',
                       type: 'video/mp4; codecs="av01.0.08M.08"'
                source src: '/images/workroom-demo.mp4', type: 'video/mp4'
              end
            end
            # Anyone can stop the loop, not only readers who set reduced motion (WCAG 2.2.2).
            # workroom.js keeps its state, label and icon in step with the video.
            button(type: 'button', class: 'video-toggle', aria: { label: 'Pause video' },
                   title: 'Pause video', data: { video_toggle: true, state: 'playing' }) do
              VideoStateIcon::PATHS.each_key { render VideoStateIcon.new(it) }
            end
          end
        end
      end

      # The one word the page leans on, defined before anything uses it.
      def definition
        p(class: 'definition') do
          plain 'A '
          dfn { 'workroom' }
          plain ' '
          plain <<~TEXT.squish
            is your own copy of a project for one task, with its own terminals that keep running
            when you close the app. Open as many as you like, side by side.
          TEXT
        end
      end

      def feature_detail
        section(class: 'feature-detail', aria: { labelledby: 'feature-detail-title' }) do
          rows, band = HIGHLIGHTS.partition { !it[:band] }

          # Working side by side is the product's signature, so its features open the section,
          # on a dark band: the terminal's own surface, in either page theme. The philosophy is
          # its heading, so the evidence follows the claim straight away. The rest follow as
          # light rows.
          div(class: 'terminal-band') do
            h2(id: 'feature-detail-title', class: 'band-title') do
              span do
                <<~TEXT.squish
                  The terminal has always been where software gets built, and with coding agents
                  it matters more than ever.
                TEXT
              end
              plain ' '
              span { 'So Workroom is built around it.' }
            end
            daemon
            band.each { feature_row(it) }
          end
          # The two light rows are both about working with agents, so they are grouped as that,
          # under a heading of their own, rather than trailing the band as afterthoughts.
          section(class: 'feature-rows', aria: { labelledby: 'agents-title' }) do
            h2(id: 'agents-title') { 'Made for working with agents' }
            rows.each { feature_row(it) }
          end
        end
      end

      # The band's lead: terminals that outlive the app, on every machine a workroom uses, held by
      # the workroomd daemon on each host. Copy and a "what survives" list beside a map of it.
      def daemon
        div(class: 'daemon') do
          div do
            h3 { 'Your terminals keep running, wherever they are' }
            p do
              <<~TEXT.squish
                Quit Workroom and everything carries on: your dev server, your tests, your agent
                mid-conversation. Open it again and every terminal is just as you left it. On
                another machine, they keep going even while your Mac is asleep.
              TEXT
            end
            ul(class: 'daemon-survives') do
              DAEMON_SURVIVES.each do |item|
                li do
                  h4 { item[:title] }
                  p { item[:body] }
                end
              end
            end
          end
          daemon_map
        end
      end

      def daemon_map
        figure(class: 'daemon-map') do
          div(class: 'daemon-app') do
            p { 'Workroom on your Mac' }
            p(class: 'daemon-note') { 'Your windows, tabs and splits' }
          end
          ul(class: 'daemon-hosts') do
            DAEMON_HOSTS.each do |host|
              li do
                div do
                  p { host[:name] }
                  p(class: 'daemon-note') { host[:note] }
                end
                div(class: 'daemon-process') do
                  span(class: 'daemon-helper') { 'helper' }
                  ul { host[:sessions].each { |session| li { session } } }
                end
              end
            end
          end
          figcaption(class: 'visually-hidden') do
            'Workroom on your Mac connects to a small helper on each machine your work runs on: ' \
              'this Mac, a container, a cloud machine or your own server. Each helper keeps the ' \
              'terminals there running.'
          end
        end
      end

      # `wide:` puts the cue under the copy at the band's full width, for a capture that needs
      # the room to be read.
      def feature_row(feature)
        return splits(feature) if feature[:splits]

        div(class: 'feature-row') do
          div(class: 'feature-copy') do
            h3 { feature[:title] }
            p { feature[:body] }
          end
          div(class: 'feature-cue') { cue(feature[:cue]) }
        end
      end

      # Two workrooms side by side, each with its own terminal splits, as skeleton panes on the
      # terminal surface. Rendered finished; workroom.js grows it to fill the viewport as it
      # arrives and builds it up step by step as the reader scrolls (SPLIT_STEPS).
      def splits(feature)
        div(class: 'splits', data: { splits: SPLIT_STEPS.to_json }) do
          div(class: 'splits-stage') do
            div(class: 'splits-layout') do
              splits_copy(feature)
              splits_window
            end
          end
        end
      end

      # The feature's title and copy, and the steps as a numbered list: what the window shows,
      # in words. workroom.js marks the step on screen and those before it; without it, the list
      # reads as how splits work.
      def splits_copy(feature)
        div(class: 'splits-copy') do
          h3 { feature[:title] }
          p { feature[:body] }
          p(class: 'splits-progress', aria: { hidden: 'true' })
          ol(class: 'splits-steps') do
            SPLIT_STEPS.each_with_index do |step, index|
              li(class: 'splits-step') do
                span(class: 'splits-step-number', aria: { hidden: 'true' }) { (index + 1).to_s }
                span { step[:caption] }
              end
            end
          end
        end
      end

      def splits_window
        figure(class: 'splits-window', role: 'img',
               aria: { label: 'Two workrooms side by side in one window. The first has ' \
                              'its terminal split right, then down; the second has its ' \
                              'terminal split down, then right, and right again.' }) do
          div(class: 'splits-chrome') { 3.times { i } }
          div(class: 'splits-body') do
            split_row do
              split_slot('w1') do
                split_workroom('acme-app') do
                  split_row do
                    split_slot('w1-left') do
                      split_col do
                        split_slot('t1') { split_pane('t1', 2) }
                        split_slot('t5') { split_pane('t5', 1) }
                      end
                    end
                    split_slot('t2') { split_pane('t2', 1) }
                  end
                end
              end
              split_slot('w2') do
                split_workroom('docs-site') do
                  split_col do
                    split_slot('w2-top') do
                      split_row do
                        split_slot('t3') { split_pane('t3', 3) }
                        split_slot('t7') { split_pane('t7', 1) }
                      end
                    end
                    split_slot('w2-bottom') do
                      split_row do
                        split_slot('t4') { split_pane('t4', 1) }
                        split_slot('t6') { split_pane('t6', 2) }
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end

      def split_row(&) = div(class: 'splits-split splits-row', &)

      def split_col(&) = div(class: 'splits-split splits-col', &)

      def split_slot(key, &) = div(class: 'splits-slot is-on', data: { slot: key }, &)

      def split_workroom(name, &)
        div(class: 'splits-workroom') do
          p(class: 'splits-workroom-name') { name }
          div(class: 'splits-workroom-body', &)
        end
      end

      # A terminal pane: a strip of tabs over a few faint lines, no text. The last step's pane
      # starts focused, matching the finished layout the page renders.
      def split_pane(key, tabs)
        div(class: ['splits-pane', ('is-focus' if key == SPLIT_STEPS.last[:focus])],
            data: { pane: key }) do
          div(class: 'splits-tabs') { tabs.times { i } }
          p(class: 'splits-command') do
            span(class: 'splits-prompt') { '%' }
            plain " #{SPLIT_COMMANDS[key]}"
          end
          div(class: 'splits-lines') { 3.times { i } }
        end
      end

      def also_in_the_box
        section(class: 'also', aria: { labelledby: 'also-title' }) do
          h2(id: 'also-title') { 'Also in the box' }

          div(class: 'also-groups') do
            ALSO.each do |group|
              div do
                h3 { group[:group] }
                ul do
                  group[:items].each do |feature|
                    li do
                      p(class: 'also-name') { feature[:title] }
                      p { feature[:body] }
                    end
                  end
                end
              end
            end
          end
        end
      end

      # A cue is a typeset mock of terminal output, or a pseudo UI of a project's workrooms or of
      # the agent's usage. All three are `role="img"` with a label, since the cue carries meaning
      # the copy doesn't.
      def cue(spec)
        if spec[:workrooms]
          workrooms_mock(spec)
        elsif spec[:mock]
          span(class: 'feature-mock', role: 'img', aria: { label: spec[:label] }) do
            spec[:mock].each { |line| span { line } }
            # The reason wraps as a sentence, at whatever width the mock has; the fix keeps
            # each action whole, so a narrow screen moves a button down rather than splitting it.
            span(class: 'mock-reason') { spec[:reason] } if spec[:reason]
            if spec[:fix]
              span(class: 'mock-fix') do
                span { "→ #{spec[:fix]}" }
                spec[:actions].each { |action| span(class: 'mock-action') { "[ #{action} ]" } }
              end
            end
          end
        elsif spec[:usage]
          usage_mock(spec)
        end
      end

      # The agent's usage, as Workroom shows it above the terminal footer: a meter each for the
      # session and the week, its bar against a pace marker, and the footer's one-line summary.
      # Rendered at the end values; workroom.js runs time forward as the reader scrolls.
      def usage_mock(spec)
        u = spec[:usage]
        states = u[:meters].map { usage_state(it, it[:used].last, it[:reset].last) }
        div(class: 'usage-mock', role: 'img', aria: { label: spec[:label] },
            data: { usage_mock: u[:meters].to_json }) do
          div(class: 'um-pop') do
            u[:meters].zip(states).each { |meter, state| usage_meter(meter, state) }
          end
          p(class: 'um-footer', aria: { hidden: 'true' }) do
            plain "#{u[:agent]} · "
            u[:meters].zip(states).each_with_index do |(meter, state), index|
              plain ' · ' if index.positive?
              plain "#{meter[:short]} "
              span(class: 'um-foot-used', data: { meter: meter[:key] }) { "#{state[:used]}%" }
              next if index.positive?

              span(class: 'um-foot-delta', data: { meter: meter[:key] }) do
                " (+#{state[:delta]}%)" if state[:deficit]
              end
            end
          end
        end
      end

      def usage_meter(meter, state)
        div(class: 'um-meter', data: { meter: meter[:key],
                                       state: state[:deficit] ? 'deficit' : 'reserve' }) do
          p(class: 'um-head') do
            span(class: 'um-title') do
              plain "#{meter[:title]} "
              span(class: 'um-used') { state[:used].to_s }
              plain '% used'
            end
            span(class: 'um-reset') { "Resets in #{usage_duration(state[:reset])}" }
          end
          # SVG, so the bar and the marker take their place from attributes: the CSP drops
          # inline styles, and the finished state has to render without JavaScript.
          svg(class: 'um-bar', viewbox: '0 0 100 10', preserveaspectratio: 'none',
              aria: { hidden: 'true' }) do |s|
            s.rect(class: 'um-track', y: 2.5, width: 100, height: 5)
            s.rect(class: 'um-fill', y: 2.5, width: state[:used], height: 5)
            s.rect(class: 'um-pace', x: state[:pace] - 0.6, width: 1.2, height: 10)
          end
          p(class: 'um-note') do
            span(class: 'um-delta') do
              "#{state[:delta]}% in #{state[:deficit] ? 'deficit' : 'reserve'}"
            end
            plain ' · '
            span(class: 'um-outlook') do
              state[:deficit] ? 'May run out before reset' : 'Lasts until reset'
            end
          end
        end
      end

      def usage_state(meter, used, reset)
        pace = ((meter[:window] - reset) * 100.0 / meter[:window]).round
        { used:, reset:, pace:, delta: (used - pace).abs, deficit: used > pace }
      end

      # 33m, 2h, 1h 35m, 4d 6h: as the app words the time to reset.
      def usage_duration(minutes)
        days, rest = minutes.divmod(1440)
        hours, mins = rest.divmod(60)
        return "#{days}d #{hours}h" if days.positive?
        return "#{mins}m" if hours.zero?

        mins.zero? ? "#{hours}h" : "#{hours}h #{mins}m"
      end

      # A project and its workrooms, like Workroom's sidebar: your own checkout on its branch,
      # then each workroom with the branch it has to itself, and room for another. Rendered with
      # the newest workroom (`added`) in place and in use; workroom.js plays it out once as it
      # comes into view: the rows arrive, then the new one is added and takes the yellow.
      def workrooms_mock(spec)
        w = spec[:workrooms]
        div(class: 'workrooms-mock', role: 'img', aria: { label: spec[:label] },
            data: { workrooms_mock: true, focus_before: w[:focus] }) do
          p(class: 'wm-project') { w[:project] }
          ul do
            li(class: 'wm-row wm-root') do
              span(class: 'wm-mark', aria: { hidden: 'true' })
              span(class: 'wm-name') { 'Your checkout' }
              span(class: 'wm-branch') { w[:root] }
            end
            w[:rows].each { |name, branch| workrooms_row(name, branch) }
            workrooms_row(*w[:added], added: true)
            li(class: 'wm-row wm-new') do
              span(class: 'wm-mark', aria: { hidden: 'true' })
              span(class: 'wm-name') { 'New workroom' }
            end
          end
        end
      end

      def workrooms_row(name, branch, added: false)
        li(class: ['wm-row', ('wm-added is-focus' if added)], data: { name: }) do
          span(class: 'wm-mark', aria: { hidden: 'true' })
          span(class: 'wm-name') { name }
          span(class: 'wm-branch') { branch }
        end
      end

      def download_close
        section(class: 'download-close', aria: { labelledby: 'download-title' }) do
          div do
            h2(id: 'download-title') { 'Make room for the next task.' }
            p do
              plain "Free and open source. Version #{version_number} is the latest " \
                    "#{release_kind}, for Macs with Apple silicon on macOS 15 or later."
            end
          end
          # What happens after the click, from the install docs, and the way in for a Mac the app
          # does not run on: the CLI runs without it.
          p(class: 'next-steps') do
            plain 'Open the download and drag Workroom into your Applications folder. It opens ' \
                  'without any security warnings and keeps itself up to date. On a different ' \
                  'computer? The '
            a(href: ::WorkroomDocs.url('get-started/install')) { 'workroom command-line tool' }
            plain ' works on Mac, Linux and Windows.'
          end
          div(class: 'close-actions') do
            download_button
            a(href: ::WorkroomDocs::BASE_PATH, data: { variant_button: true, variant: 'quiet' }) do
              'Read the docs'
            end
          end
        end
      end

      def page_footer
        footer(class: 'site-footer') do
          div do
            p(class: 'codaset-credit') do
              img(src: '/images/mark.svg', alt: '', width: 16, height: 16)
              plain 'Workroom by Codaset'
            end
            nav(aria: { label: 'Footer' }) do
              a(href: ::WorkroomDocs::BASE_PATH) { 'Docs' }
              a(href: WorkroomRelease::REPO_URL) { 'GitHub' }
              a(href: "#{WorkroomRelease::REPO_URL}/releases") { 'Changelog' }
            end
            # Develop with Style's wordmark, as its own sites' footers carry it.
            a(class: 'dws', href: 'https://developwithstyle.com',
              aria: { label: 'Developed with Style' }) do
              i { 'developed' }
              plain ' { with: '
              em { 'style' }
              plain '; }'
            end
          end
        end
      end

      # The page's one primary action, in Workroom's yellow (a fill, never text).
      def download_button
        a(href: download_url, data: { variant_button: true, variant: 'download' }) do
          download_icon
          plain 'Download for Mac'
        end
      end

      def release = @release ||= WorkroomRelease.latest

      def latest_version = release[:version]

      # "3.0.0", for sentences, where "Version 3.0.0" reads better than "v3.0.0".
      def version_number = latest_version.delete_prefix('v')

      # We offer prereleases as well as GA (see WorkroomRelease::OFFERED_CHANNELS), so the copy
      # can't assert either one. The feed states the channel outright, which beats inferring it
      # from a semver suffix: `pre` is what makes a build a prerelease, not the version string.
      def release_kind = release[:channel] ? 'prerelease' : 'release'

      def download_url = release[:download_url]

      def download_icon = render DownloadIcon.new
  end
end
