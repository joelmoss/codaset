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

    # The themes illustration. THEME_COUNT is how many themes the app bundles: the entries in
    # ThemeCatalog.bundledThemes (macapp's BundledThemes.generated.swift), one per Ghostty theme
    # file in macapp/Resources/ghostty/themes, whose CHECKSUMS file lists the same 854. That folder
    # holds 857 files, but three of them (CHECKSUMS, LICENSE, SOURCE.md) are not themes.
    THEME_COUNT = 854

    # The burst's swatches: 80 of those bundled themes, taken at an even stride through the sorted
    # list (as the themes video does), each as its name, then background, foreground and palette
    # 1, 2, 4, 5 and 6 (red, green, blue, magenta, cyan), parsed from the theme files on
    # 2026-11-23. Baked in, so nothing is fetched at runtime; workroom.js draws them.
    THEME_SWATCHES = [
      ['0x96f', '262427 fcfcfa ff666d b3e03a 00cde8 a392e8 9deaf6'],
      ['Acid Lime', '080c05 d4efbc ff3344 97e63c 4deca0 a6ff6b 50ffb4'],
      ['Aizen Dark', '1a1a1a d0d6f0 f08898 a4e09c 84b4f8 c8a2f4 90dcd0'],
      ['Andromeda', '262a33 e5e5e5 cd3131 05bc79 2472c8 bc3fbc 0fa8cd'],
      ['Atlas Ragnarok', '000000 ffffff ff8080 99ffe4 a0a0a0 3b82f6 99ffe4'],
      ['Ayu', '0b0e14 bfbdb6 ea6c73 7fd962 53bdfa cda1fa 90e1c6'],
      ['Bauhaus Light', 'e5dbd3 2b2119 c5031f 546903 4060a3 9935a2 036d6c'],
      ['Black Metal (Dark Funeral)', '000000 c1c1c1 5f8787 d0dfee 888888 999999 aaaaaa'],
      ['Blue Berry Pie', '1c0c28 babab9 99246e 5cb1b3 90a5bd 9d54a7 7e83cc'],
      ['Breeze', '31363b eff0f1 ed1515 11d116 1d99f3 9b59b6 1abc9c'],
      ['Caliche', '55452f fff0d5 ebad90 87c79e 91c1d6 d2afc4 76c9c4'],
      ['Catppuccin Frappe', '303446 c6d0f5 e78284 a6d189 8caaee f4b8e4 81c8be'],
      ['Cholla', '394122 fff0d4 ee9a74 83cb8f 82bdd8 d79abb 75d0c6'],
      ['Clu', '000d15 fdd48d f60004 00b5e4 e96700 e96700 ffffff'],
      ['Coffee Theme', 'f5deb3 000000 c91b00 00c200 0225c7 ca30c7 00b8ba'],
      ['Cutie Pro', '181818 d5d0c9 f56e7f bec975 42d9c5 d286b7 37cb8a'],
      ['Daybreaker', 'fffaf6 1e1e1e 9f1717 075523 1452ad 6f2d9b 005064'],
      ['Desert Thunder', '31485a f5f1df f5a08c 98d9ad a8d2f0 dcb4df 9de1df'],
      ['Doom One', '282c34 bbc2cf ff6c6b 98be65 a9a1e1 c678dd 51afef'],
      ['Duskfox', '232136 e0def4 eb6f92 a3be8c 569fba c4a7e7 9ccfd8'],
      ['Electron Highlighter', '23283d a5b6d4 ff6c8d 00ffc3 77abff daa4f4 00e5ff'],
      ['Espresso', '323232 ffffff d25252 a5c261 6c99bb d197d9 bed6ff'],
      ['Fahrenheit', '000000 ffffce cda074 9e744d 7f0e0f 734c4d 979797'],
      ['Flexoki Dark', '100f0f cecdc3 d14d41 879a39 4385be ce5d97 3aa99f'],
      ['Galaxy', '1d2837 ffffff f9555f 21b089 589df6 944d95 1f9ee7'],
      ['GitHub Light Colorblind', 'ffffff 24292f b35900 0550ae 0969da 8250df 1b7c83'],
      ['Golden Mischief', 'd7b37a 30233d 8b1838 145232 233f88 632b85 005058'],
      ['Grey Green', '002a1a ffffff fe1414 74ff00 00deff ff00f0 00ffbc'],
      ['Gruvbox Material Dark', '282828 d4be98 ea6962 a9b665 7daea3 d3869b 89b482'],
      ['Harper', '010101 a8a49d f8b63f 7fb5e1 489e48 b296c6 f5bfd7'],
      ['Hipster Green', '100b05 84c138 b6214a 00a600 246eb2 b200b2 00a6b2'],
      ['Hurtado', '000000 dbdbdb ff1b00 a5e055 496487 fd5ff1 86e9fe'],
      ['Iceberg Dark', '161821 c6c8d1 e27878 b4be82 84a0c6 a093c7 89b8c2'],
      ['JetBrains Islands Dark', '191a1c bcbec4 f75464 6aab73 56a8f5 c77dbb 2aacb8'],
      ['Kanso Mist', '22262d c5c9c7 c4746e 8a9a7b 8ba4b0 a292a3 8ea4a2'],
      ['Karma Light HC', 'ffffff 000000 c01650 1a6e1c 2f5e9e 4d2d9a 2f5e9e'],
      ['Lab Fox', '2e2e2e ffffff fc6d26 3eb383 db3b21 6b40a8 6e49cb'],
      ['Lit Cell', '0c110e cfddd3 ff6b6b 3df2a0 6fb3f2 c99af2 48d6cf'],
      ['Lumina Canopy Light', 'f1f9ef 1e3323 860c2c 337545 046aa7 864c82 007184'],
      ['Lumina Harbor Light', 'fbf5ec 1c2d4f 8c1c1d 19784d 0468a4 8b499a 046871'],
      ['Lumina Parchment Light', 'f9efda 352516 912918 2d7341 2e5fb0 87418e 006e81'],
      ["Madman's Diary", '1a0e17 f4e7d7 8b1e3e d25944 fbbf24 a855f7 ef4444'],
      ['Mathias', '000000 bbbbbb e52222 a6e32d c48dff fa2573 67d9f0'],
      ['Mesila One', '1b1f23 e9fae3 93867f 5cc8ff dec1ff 7d70ba 5cc8ff'],
      ['Modus Operandi', 'ffffff 000000 a60000 006800 0031a9 721045 005e8b'],
      ['Mona Lisa', '120b0d f7d66a 9b291c 636232 515c5d 9b1d29 588056'],
      ['Monokai Soda', '1a1a1a c4c5b5 f4005f 98e024 9d65ff f4005f 58d1eb'],
      ['Motel Vacancy', '10070d f8edf4 f3838e 7bd09e 8db2e8 d7a0e4 7dd2d7'],
      ['Neon Purple', '291b47 e5e5e5 cd0d76 03eba5 00bfff ff00e0 9aa5ed'],
      ['Night Owl', '011627 d6deeb ef5350 22da6e 82aaff c792ea 21c7a8'],
      ['Noctis Bordo', '322a2d cbbec2 e66533 49e9a6 49ace9 df769b 49d6e9'],
      ['Nord', '2e3440 d8dee9 bf616a a3be8c 81a1c1 b48ead 88c0d0'],
      ['Obsurdian', '0a0a0a f5f5f5 ff6b6b 66d98b 82aaff ff8fd1 8be9f4'],
      ['One Half Light', 'fafafa 383a42 e45649 50a14f 0184bc a626a4 0997b3'],
      ['Oxide', '161616 cecece ed756e 5bb661 3ba6f5 968ff7 00baaa'],
      ['Patina', '0e1613 dce5de d9603f 9fc08c 5fc9b0 d7b45a 7fd0c0'],
      ['Peppermint', '000000 c8c8c8 e74669 89d287 449fd0 da62dc 65aaaf'],
      ['Poimandres', '1a1e28 a6accd d0679d 5de4c7 89ddff fcc5e9 add7ff'],
      ['Primary', 'ffffff 000000 db4437 0f9d58 4285f4 db4437 4285f4'],
      ['Purple Portal', '160528 faf5ff fb7185 34d399 facc15 38bdf8 580ff0'],
      ['Rainbows and Unicorns Mane', '14131a e9e7f2 eb413a 68c44a 3092e2 b866d6 45c8c0'],
      ['Red Alert', '762423 ffffff d62e4e 71be6b 489bee e979d7 6bbeb8'],
      ['Rhoads LP', 'fdf7e8 2b2618 c5423a 5f8f4f 5b7fd6 a678d6 46c5c3'],
      ['Royal Rhapsody', 'f0e6d8 2d2b3b 843344 386f55 2b537b 6d446f 29686c'],
      ['Sandstone Warm', 'fdf6e3 3e3220 cf2522 5d7b00 0d6eb2 b52d6e 037a71'],
      ['SeedFlip Coral', 'ffffff 1d1d1d bd0f0f 0fbd49 0f58bd bd0fbd 0fbdbd'],
      ['Selenized Black', '181818 b9b9b9 ed4a46 70b433 368aeb eb6eb7 3fc5b7'],
      ['Sequoia Retro Light', 'edeef2 282930 5f7982 4a704e 456a82 c99730 8a6539'],
      ['SilkCircuit Dawn', 'faf8ff 2b2540 c1272d 1d6e46 1454dc b40077 006e72'],
      ['Snazzy Soft', '282a36 eff0eb ff5c57 5af78e 57c7ff ff6ac1 9aedfe'],
      ['Spacegray', '20242d b3b8c3 b04b57 87b379 7d8fa4 a47996 85a7a5'],
      ['Squirrelsong Dark', '372920 b19b89 ba4138 468336 4395c6 855fb8 2f9794'],
      ['Sumi Ink', '1e1b18 e6dcc6 c0503f 7f9a6a 6f86a8 a66b86 6fa39a'],
      ['Syncopation', '0e1317 d6dad4 e8705e 94c27e 6fa3d8 d08aa3 4dbaae'],
      ['Terafox', '152528 e6eaea e85c51 7aa4a1 5a93aa ad5c7c a1cdd8'],
      ['Token Light', 'faf9f5 2a2920 b05555 3f643c 527594 7c619a 2d6c6c'],
      ['Tomorrow Night Eighties', '2d2d2d cccccc f2777a 99cc99 6699cc cc99cc 66cccc'],
      ["Unalive 'Em All", '110c0b eee3dd ec514a 81bb7a 78aef0 c68bd8 68c7c7'],
      ['Vercel Light', 'fbfbfa 24292f cf2f36 18703a 1a5fb4 7e3ab8 0b7268'],
      ['Wasteland Terminal', '050b05 18ff62 26b34f 18ff62 3e9b67 64b879 60e899']
    ].freeze

    # The Settings ▸ Themes window the burst gathers into: the family on screen (its light and
    # dark themes on the stage), and the grid's tiles, in order, the chosen one and the favourites
    # marked. A narrow screen shows the first six. Colours are from the same theme files: name,
    # then background, foreground and palette 1, 2, 4, 5 and 6.
    THEME_SETTINGS = {
      family: 'Catppuccin',
      light: ['Catppuccin Latte', 'eff1f5 4c4f69 d20f39 40a02b 1e66f5 ea76cb 179299'],
      dark: ['Catppuccin Mocha', '1e1e2e cdd6f4 f38ba8 a6e3a1 89b4fa f5c2e7 94e2d5'],
      tiles: [
        ['Catppuccin Mocha', '1e1e2e cdd6f4 f38ba8 a6e3a1 89b4fa f5c2e7 94e2d5', :current, :star],
        ['Dracula', '282a36 f8f8f2 ff5555 50fa7b bd93f9 ff79c6 8be9fd'],
        ['TokyoNight Storm', '24283b c0caf5 f7768e 9ece6a 7aa2f7 bb9af7 7dcfff', :star],
        ['Rose Pine', '191724 e0def4 eb6f92 31748f 9ccfd8 c4a7e7 ebbcba'],
        ['Nord', '2e3440 d8dee9 bf616a a3be8c 81a1c1 b48ead 88c0d0'],
        ['Gruvbox Dark', '282828 ebdbb2 cc241d 98971a 458588 b16286 689d6a'],
        ['Kanagawa Wave', '1f1f28 dcd7ba c34043 76946a 7e9cd8 957fb8 6a9589'],
        ['Everforest Dark Med', '232a2e d3c6aa e67e80 a7c080 7fbbb3 d699b6 83c092'],
        ['Ayu Mirage', '1f2430 cccac2 ed8274 87d96c 6dcbfa dabafa 90e1c6'],
        ['GitHub Dark Dimmed', '22272e adbac7 f47067 57ab5a 539bf5 b083f0 39c5cf'],
        ['Monokai Pro', '2d2a2e fcfcfa ff6188 a9dc76 fc9867 ab9df2 78dce8'],
        ['Tomorrow Night', '1d1f21 c5c8c6 cc6666 b5bd68 81a2be b294bb 8abeb7']
      ]
    }.freeze

    # The scattered field behind the window: every other burst swatch comes to rest here, at a
    # place (percent of the field), tilt (degrees) and depth (its scale; the farthest are blurred
    # and faintest). Seeded, so every render is the same, and kept off the middle, where the
    # window and the head over it sit, so nothing busy shows right behind either.
    THEME_FIELD = begin
      random = Random.new(854)
      spots = []
      THEME_SWATCHES.each_slice(2).map(&:first).each_with_index.map do |(_name, colors), index|
        spot = nil
        200.times do
          x = random.rand(2.0..98.0)
          y = random.rand(3.0..97.0)
          next if x.between?(16, 84) && y.between?(14, 78)
          next if spots.any? { |sx, sy| (((sx - x) / 1.6)**2) + ((sy - y)**2) < 70 }

          spot = [x, y]
          break
        end
        spot ||= [random.rand(2.0..98.0),
                  [random.rand(3.0..12.0), random.rand(82.0..97.0)].sample(random:)]
        spots << spot
        { x: spot[0].round(1), y: spot[1].round(1), colors:, index: index * 2,
          tilt: random.rand(-24.0..24.0).round(1), depth: random.rand(0.55..1.3).round(2) }
      end.freeze
    end
    # The highlighted features, one row each. `cue` is a typeset mock of terminal output
    # (`mock:`) or a pseudo UI of a project's workrooms (`workrooms:`), the agent's usage
    # (`usage:`) or its themes (`themes:`, scroll-driven, like the one with `splits:`, which is
    # the scroll-driven illustration instead of a cue).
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
        title: 'Hundreds of themes, a keystroke away',
        body: 'Choose from hundreds of themes, or bring your own, and pair a light one with a ' \
              "dark one to follow your Mac's appearance.",
        claim: "Press ⌘⇧K from anywhere to try them live with ↑\u00a0and\u00a0↓, and star " \
               'your favourites to see just those.',
        cue: { themes: { count: THEME_COUNT, field: THEME_FIELD, settings: THEME_SETTINGS },
               label: "Workroom's Settings, on its Themes pane: the Catppuccin family's " \
                      'light and dark themes side by side, the dark one on screen, over a grid ' \
                      'of themes, each in its own colours, Catppuccin Mocha chosen and two ' \
                      'favourites starred. Around it, swatches of more of the ' \
                      "#{THEME_COUNT} themes Workroom comes with." },
        band: true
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
        title: 'Split anything', quip: 'Splitsville! Splittastic! Splitoon!',
        claim: 'Put workrooms side by side, even from different projects, and split their ' \
               'terminals right or down. Each one keeps its own splits.',
        band: true, splits: true
      }
    ].freeze

    # The splits illustration: workrooms (labelled frames) and their terminals (panes), built
    # up one step at a time as the reader scrolls. `on` names the slots a step adds; `focus` is
    # the pane that takes the yellow. The steps have no captions: the window shows them, and its
    # label describes where they end. The page renders the last step, so without JavaScript, or
    # with reduced motion, the reader sees the finished layout, still.
    # What each splits pane is running: one line, so the finished window reads as real work (an
    # agent, a server, tests) rather than empty boxes. The rest of the pane stays skeletal. At
    # most seven characters, so each still fits a pane of the finished window on a phone.
    SPLIT_COMMANDS = {
      't1' => 'claude', 't2' => 'bin/dev', 't3' => 'codex', 't4' => 'vite',
      't5' => 'rspec', 't6' => 'git log', 't7' => 'vitest'
    }.freeze

    SPLIT_STEPS = [
      { on: %w[w1 w1-left t1], focus: 't1' },
      { on: %w[t2], focus: 't2' },
      { on: %w[w2 w2-top t3], focus: 't3' },
      { on: %w[w2-bottom t4], focus: 't4' },
      { on: %w[t6], focus: 't6' },
      { on: %w[t5], focus: 't5' },
      { on: %w[t7], focus: 't7' }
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

    # The order of a theme's colours in THEME_SWATCHES and THEME_SETTINGS: background, foreground,
    # then palette 1, 2, 4, 5 and 6.
    PALETTE = %i[bg fg red green blue magenta cyan].freeze

    # A theme's colour string as a hash of PALETTE names to CSS hex colours.
    def self.palette(colors) = PALETTE.zip(colors.split.map { "##{it}" }).to_h

    # Workroom's Settings window on its Themes pane, drawn as SVG so every colour is a fill
    # attribute (the CSP drops inline styles, and it must render without JavaScript). The window is
    # painted from the chosen theme's tokens, derived as the app's ThemeTokens derives them; each
    # tile and stage preview in its own theme's colours. `wide` and `narrow` are two layouts of
    # the same pane, one shown per screen width; the narrow one has six tiles.
    class ThemesSettings < Phlex::SVG
      LAYOUTS = {
        wide: { w: 800, h: 600, pad: 24, title: [60, 20], stage: [76, 206], head: 102, label: 12,
                seg: [580, 88, 176, 22], previews: [122, 110, 300, [88, 412]], names: 254,
                bar: [298, 28, 216, 476, 300], grid: [344, 4, 176, 16, 52, 82], tiles: 12 },
        narrow: { w: 360, h: 568, pad: 16, title: [54, 18], stage: [70, 190], head: 94,
                  label: 11, seg: [196, 81, 138, 20], previews: [114, 96, 148, [24, 188]],
                  names: 232, bar: [274, 26, 150, 176, 168], grid: [314, 2, 158, 12, 50, 80],
                  tiles: 6 }
      }.freeze

      def initialize(settings, layout)
        @settings = settings
        @layout = layout
        @l = LAYOUTS.fetch(layout)
        @chrome = tokens(settings[:dark][1])
      end

      def view_template
        l = @l
        c = @chrome
        svg(class: "tm-settings tm-#{@layout}", viewbox: "0 0 #{l[:w]} #{l[:h]}",
            aria: { hidden: 'true' }) do
          defs do
            filter(id: "tm-shadow-#{@layout}", x: '-10%', y: '-10%', width: '120%',
                   height: '130%') do
              feDropShadow(dx: 0, dy: 12, stdDeviation: 16, 'flood-color': 'black',
                           'flood-opacity': 0.4)
            end
          end
          g(class: 'tm-frame') do
            rect(width: l[:w], height: l[:h], rx: 14, fill: c[:bg],
                 filter: "url(#tm-shadow-#{@layout})")
            rect(x: 0.5, y: 0.5, width: l[:w] - 1, height: l[:h] - 1, rx: 13.5, fill: 'none',
                 stroke: c[:fg], 'stroke-opacity': 0.14)
            3.times do |n|
              circle(cx: 20 + (n * 15), cy: 20, r: 5, fill: c[:fg], 'fill-opacity': 0.2)
            end
            label('Settings', l[:w] / 2, 24, 12, c[:fg], opacity: 0.5, anchor: 'middle')
            label('Themes', l[:pad], l[:title][0], l[:title][1], c[:fg], weight: 700)
            stage
            browser_bar
            tile_labels
          end
          tiles
        end
      end

      private

        def hex(color) = color.delete('#').scan(/../).map { it.to_i(16) }

        def mix(from, to, fraction)
          a = hex(from)
          b = hex(to)
          a.zip(b).map do |x, y|
            Kernel.format('%<v>02x', v: (x + ((y - x) * fraction)).round)
          end.join.prepend('#')
        end

        # ThemeTokens: panel is the background blended 5.5% toward the foreground, the accent is
        # palette 4, a selected row is the panel blended 22% toward the accent, and text on the
        # accent is black or white, whichever reads.
        def tokens(colors)
          palette = Pages::Workroom.palette(colors)
          bg, fg, blue = palette.values_at(:bg, :fg, :blue)
          panel = mix(bg, fg, 0.055)
          luminance = hex(blue).zip([0.2126, 0.7152, 0.0722]).sum do |v, w|
            c = v / 255.0
            (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055)**2.4) * w
          end
          palette.merge(panel:, accent: blue, row: mix(panel, blue, 0.22),
                        on_accent: luminance > 0.3 ? '#000000' : '#ffffff',
                        control: mix(bg, fg, 0.14))
        end

        def label(content, left, baseline, size, color, opacity: 1, weight: nil, anchor: nil)
          text(x: left, y: baseline, 'font-size': size, 'font-weight': weight,
               'text-anchor': anchor, fill: color, 'fill-opacity': (opacity if opacity < 1)) do
            content
          end
        end

        def stage
          l = @l
          c = @chrome
          top, height = l[:stage]
          pad = l[:pad]
          rect(x: pad, y: top, width: l[:w] - (pad * 2), height:, rx: 12, fill: c[:panel],
               stroke: c[:fg], 'stroke-opacity': 0.1)
          label('Theme family', pad + 18, l[:head], l[:label], c[:fg], opacity: 0.55)
          label(@settings[:family], pad + 18 + (l[:label] * 6.6), l[:head], l[:label] + 1, c[:fg],
                weight: 600)
          segmented(l[:seg], %w[System Light Dark], 0, l[:label] - 1)

          size, ph, pw, xs = l[:previews]
          [@settings[:light], @settings[:dark]].zip(xs).each_with_index do |((name, colors), x), n|
            preview(tokens(colors), [x, size, pw, ph], on_screen: n == 1)
            label("#{n.zero? ? '☀' : '☾'} #{name}", x + (pw / 2), l[:names], l[:label] - 0.5,
                  c[:fg], opacity: 0.7, anchor: 'middle')
          end
        end

        # A miniature Workroom window in a theme: a sidebar with a selected row, a tab strip and
        # three lines of terminal. Under a neutral wash workroom.js lifts as the window lands.
        def preview(theme, box, on_screen:)
          t = theme
          x, y, w, h = box
          side = w * 0.28
          rect(x:, y:, width: w, height: h, rx: 8, fill: t[:bg])
          rect(x:, y:, width: side, height: h, rx: 8, fill: t[:panel])
          rect(x: x + side - 8, y:, width: 8, height: h, fill: t[:panel])
          rect(x: x + side, y:, width: 0.75, height: h, fill: t[:fg], 'fill-opacity': 0.12)
          [0.6, 0.8, 0.5, 0.7].each_with_index do |width, n|
            row_y = y + 18 + (n * 15)
            if n == 1
              rect(x: x + 5, y: row_y - 5, width: side - 10, height: 14, rx: 4, fill: t[:row])
            end
            rect(x: x + 10, y: row_y, width: (side - 20) * width, height: 4, rx: 2,
                 fill: n == 1 ? t[:accent] : t[:fg], 'fill-opacity': n == 1 ? 0.7 : 0.18)
          end
          rect(x: x + side + 0.75, y:, width: w - side - 0.75, height: 20, fill: t[:panel])
          rect(x: x + side + 8, y: y + 5, width: 40, height: 10, rx: 3, fill: t[:bg])
          rect(x: x + side + 54, y: y + 8.5, width: 26, height: 3, rx: 1.5, fill: t[:fg],
               'fill-opacity': 0.2)
          # Clipped to the preview, as a narrow one is too small for the whole line.
          clip = "tm-preview-#{@layout}-#{on_screen ? 'dark' : 'light'}"
          defs { clipPath(id: clip) { rect(x:, y:, width: w, height: h, rx: 8) } }
          g(clip_path: "url(##{clip})") do
            terminal_lines(t, [x + side + 10, y + 40], 14, @layout == :wide ? 9.5 : 8.5)
          end
          rect(x: x + 0.5, y: y + 0.5, width: w - 1, height: h - 1, rx: 7.5, fill: 'none',
               stroke: t[:fg], 'stroke-opacity': 0.14)
          # The wash: the preview before it takes the theme's colours.
          g(class: 'tm-neutral') do
            rect(x:, y:, width: w, height: h, rx: 8, fill: @chrome[:panel])
            rect(x: x + 0.5, y: y + 0.5, width: w - 1, height: h - 1, rx: 7.5,
                 fill: @chrome[:fg], 'fill-opacity': 0.05, stroke: @chrome[:fg],
                 'stroke-opacity': 0.14)
          end
          return if !on_screen

          c = @chrome
          rect(x: x - 4, y: y - 4, width: w + 8, height: h + 8, rx: 11, fill: 'none',
               stroke: c[:accent], 'stroke-width': 2)
          pill = @layout == :wide ? 58 : 52
          rect(x: x + w - pill - 6, y: y - 9, width: pill, height: 16, rx: 8, fill: c[:accent])
          label('On screen', x + w - 6 - (pill / 2), y + 2.5, 9, c[:on_accent], weight: 600,
                                                                                anchor: 'middle')
        end

        def terminal_lines(theme, origin, pitch, size)
          t = theme
          x, y = origin
          text(x:, y:, class: 'tm-mono', 'font-size': size) do
            tspan(fill: t[:cyan]) { '~/app' }
            tspan(fill: t[:magenta]) { ' main' }
            tspan(fill: t[:green]) { ' ❯ ' }
            tspan(fill: t[:blue]) { '█' }
          end
          text(x:, y: y + pitch, class: 'tm-mono', 'font-size': size, fill: t[:green]) do
            '+ let theme = "new"'
          end
          text(x:, y: y + (pitch * 2), class: 'tm-mono', 'font-size': size, fill: t[:red]) do
            '- let theme = "old"'
          end
        end

        def segmented(box, names, selected, size)
          x, y, w, h = box
          on = selected
          c = @chrome
          each = w / names.size.to_f
          rect(x:, y:, width: w, height: h, rx: 6, fill: c[:fg], 'fill-opacity': 0.08)
          rect(x: x + 2 + (each * on), y: y + 2, width: each - 4, height: h - 4, rx: 5,
               fill: c[:control])
          names.each_with_index do |name, n|
            label(name, x + (each * (n + 0.5)), y + (h / 2) + (size * 0.36), size, c[:fg],
                  opacity: n == on ? 1 : 0.65, weight: (600 if n == on), anchor: 'middle')
          end
        end

        # Family, Light or Dark (on Dark, so the tiles are single themes), then a search field
        # with the favourites filter at its end.
        def browser_bar
          l = @l
          c = @chrome
          y, h, seg_w, search_x, search_w = l[:bar]
          segmented([l[:pad], y, seg_w, h], %w[Family Light Dark], 2, l[:label])
          rect(x: search_x, y:, width: search_w, height: h, rx: 7, fill: c[:fg],
               'fill-opacity': 0.08, stroke: c[:fg], 'stroke-opacity': 0.12)
          circle(cx: search_x + 14, cy: y + (h / 2) - 1.5, r: 4.5, fill: 'none', stroke: c[:fg],
                 'stroke-opacity': 0.5, 'stroke-width': 1.5)
          path(d: "M#{search_x + 17.5} #{y + (h / 2) + 2}l3.5 3.5", stroke: c[:fg],
               'stroke-opacity': 0.5, 'stroke-width': 1.5, 'stroke-linecap': 'round')
          label('Search themes', search_x + 27, y + (h / 2) + (l[:label] * 0.36), l[:label], c[:fg],
                opacity: 0.4)
          star([search_x + search_w - 16, y + (h / 2)], 6.5, filled: false)
        end

        def star(center, radius, filled:, css: nil)
          cx, cy = center
          points = Array.new(10) do |n|
            r = n.even? ? radius : radius * 0.45
            angle = (Math::PI * n / 5) - (Math::PI / 2)
            "#{(cx + (r * Math.cos(angle))).round(2)},#{(cy + (r * Math.sin(angle))).round(2)}"
          end
          polygon(points: points.join(' '), class: css, 'stroke-linejoin': 'round',
                  fill: filled ? @chrome[:accent] : 'none',
                  stroke: filled ? @chrome[:accent] : @chrome[:fg],
                  'stroke-opacity': (filled ? 1 : 0.5), 'stroke-width': 1.2)
        end

        def tile_slots
          top, cols, w, gap, h, pitch = @l[:grid]
          @settings[:tiles].first(@l[:tiles]).each_with_index.map do |(name, colors, *marks), n|
            { name:, colors:, marks:, x: @l[:pad] + ((n % cols) * (w + gap)),
              y: top + ((n / cols) * pitch), w:, h: }
          end
        end

        # Each tile's name, and the marks that belong to the window rather than the tile: the
        # chosen one's ring and tick, and the favourites' stars. The stars on tiles after the
        # first pop on as the window lands.
        def tile_labels
          c = @chrome
          tile_slots.each do |tile|
            x, y, w, h = tile.values_at(:x, :y, :w, :h)
            current = tile[:marks].include?(:current)
            label(tile[:name], x + 2, y + h + 15, @l[:label], current ? c[:accent] : c[:fg],
                  opacity: current ? 1 : 0.8, weight: current ? 600 : 500)
            if tile[:marks].include?(:star)
              star([x + w - 7, y + h + 10.5], 6, filled: true,
                                                 css: ('tm-pop' if !current))
            end
            next if !current

            rect(x: x - 4, y: y - 4, width: w + 8, height: h + 8, rx: 9, fill: 'none',
                 stroke: c[:accent], 'stroke-width': 2)
            circle(cx: x + w - 10, cy: y + 10, r: 7, fill: c[:accent])
            path(d: "M#{x + w - 13.5} #{y + 10}l2.5 2.5 4.5-5", fill: 'none',
                 stroke: c[:on_accent], 'stroke-width': 1.6, 'stroke-linecap': 'round',
                 'stroke-linejoin': 'round')
          end
        end

        # The tiles: three lines of terminal in each theme's colours. workroom.js flies each one
        # in from the burst to its place in the grid.
        def tiles
          tile_slots.each do |tile|
            x, y, w, h = tile.values_at(:x, :y, :w, :h)
            t = tokens(tile[:colors])
            g(class: 'tm-tile', data: { x: x + (w / 2.0), y: y + (h / 2.0), w: }) do
              rect(x:, y:, width: w, height: h, rx: 6, fill: t[:bg], stroke: t[:fg],
                   'stroke-opacity': 0.16)
              terminal_lines(t, [x + 10, y + 16], 14, 9.5)
            end
          end
        end
    end

    # The scattered field: swatches like the video's, a theme's background with three lines of
    # its palette, each placed in percent of the field, so it spreads to whatever size the field
    # is. workroom.js moves them through the burst to these places.
    class ThemesField < Phlex::SVG
      def initialize(field) = @field = field

      def view_template
        svg(class: 'tm-field', aria: { hidden: 'true' }) do
          defs do
            filter(id: 'tm-far', x: '-20%', y: '-20%', width: '140%', height: '140%') do
              feGaussianBlur(stdDeviation: 2.2)
            end
          end
          @field.each { |swatch| flake(swatch) }
        end
      end

      private

        def flake(swatch)
          bg, fg, red, green, blue, magenta, cyan =
            Pages::Workroom.palette(swatch[:colors]).values_at(*PALETTE)
          depth = swatch[:depth]
          svg(x: "#{swatch[:x]}%", y: "#{swatch[:y]}%", overflow: 'visible') do
            g(class: 'tm-fs', data: { i: swatch[:index], d: depth }) do
              g(class: 'tm-fs-size') do
                g(transform: "rotate(#{swatch[:tilt]}) scale(#{depth})",
                  opacity: (0.16 + (0.34 * ((depth - 0.55) / 0.75))).round(2),
                  filter: ('url(#tm-far)' if depth < 0.75)) do
                  rect(x: -75, y: -46, width: 150, height: 92, rx: 10, fill: bg, stroke: fg,
                       'stroke-opacity': 0.2)
                  rect(x: -63, y: -30, width: 38, height: 8, rx: 2, fill: cyan)
                  rect(x: -20, y: -30, width: 28, height: 8, rx: 2, fill: magenta)
                  rect(x: 13, y: -31, width: 6, height: 10, fill: blue)
                  rect(x: -63, y: -6, width: 107, height: 8, rx: 2, fill: green)
                  rect(x: -63, y: 18, width: 88, height: 8, rx: 2, fill: red)
                end
              end
            end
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
        return themes(feature) if feature.dig(:cue, :themes)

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
              scene_head(feature)
              splits_window
            end
          end
        end
      end

      def splits_window
        figure(class: 'splits-window', role: 'img',
               aria: { label: 'Two workrooms side by side in one window, from different ' \
                              'projects, each with its own terminal splits. The first has ' \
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

      # The themes row: the cue alone, at the band's width, in a track of its own, so workroom.js
      # can hold it under the header and scrub its burst with the scroll, as the splits do. Its
      # head sits over the window as the splits' does over theirs; the scene below it is the
      # room the window sizes itself to.
      def themes(feature)
        div(class: 'themes', aria: { labelledby: 'themes-title' }, role: 'group') do
          div(class: 'themes-stage') do
            render ThemesField.new(feature.dig(:cue, :themes, :field))
            scene_head(feature, id: 'themes-title')
            div(class: 'themes-scene') { cue(feature[:cue]) }
          end
        end
      end

      # The head of a full-width scene (themes, splits), centred over it: the title, a playful
      # line if it has one, and the claim, the one thing the scene is there to say. A body, if
      # any, is for screen readers: the picture shows it.
      def scene_head(feature, id: nil)
        div(class: 'scene-head') do
          h3(id:) { feature[:title] }
          p(class: 'scene-quip') { feature[:quip] } if feature[:quip]
          p(class: 'visually-hidden') { feature[:body] } if feature[:body]
          p(class: 'scene-claim') { feature[:claim] }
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

      # A terminal pane: a strip of tabs, the command it is running, and faint lines of output. The
      # last step's pane starts focused, matching the finished layout the page renders.
      def split_pane(key, tabs)
        div(class: ['splits-pane', ('is-focus' if key == SPLIT_STEPS.last[:focus])],
            data: { pane: key }) do
          div(class: 'splits-tabs') { tabs.times { i } }
          p(class: 'splits-command') do
            span(class: 'splits-prompt') { '%' }
            plain " #{SPLIT_COMMANDS[key]}"
          end
          div(class: 'splits-lines') { 14.times { i } }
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

      # A cue is a typeset mock of terminal output, or a pseudo UI of a project's workrooms, the
      # agent's usage or its themes. All are `role="img"` with a label, since the cue carries
      # meaning the copy doesn't.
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
        elsif spec[:themes]
          themes_mock(spec)
        end
      end

      # The first beat of the themes video, rebuilt: real themes' swatches burst out while a count
      # runs up to THEME_COUNT; a dozen land as the tiles of the Settings ▸ Themes window, which
      # resolves around them, and the rest settle into a field behind it. Rendered finished (the
      # window, the field at rest, the count hidden); workroom.js scrubs it with the scroll.
      def themes_mock(spec)
        t = spec[:themes]
        figure(class: 'themes-mock', role: 'img', aria: { label: spec[:label] }) do
          render ThemesSettings.new(t[:settings], :wide)
          render ThemesSettings.new(t[:settings], :narrow)
          p(class: 'tm-count') do
            span(class: 'tm-count-number') { t[:count].to_s }
            span(class: 'tm-count-label') { 'Themes'.each_char { |letter| span { letter } } }
          end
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
