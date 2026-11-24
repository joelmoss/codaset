# frozen_string_literal: true

require 'test_helper'

class PagesControllerTest < ActionDispatch::IntegrationTest
  RELEASE = { version: 'v9.9.9', download_url: 'https://example.com/workroom.dmg',
              channel: nil }.freeze

  # The test cache store is :null_store, so WorkroomRelease.latest hits the real appcast over
  # HTTP on every render of /workroom. Stub it to a fixed release so these tests are
  # deterministic and don't depend on the network.
  def visit_workroom(release = RELEASE)
    original = WorkroomRelease.method(:latest)
    WorkroomRelease.define_singleton_method(:latest) { release }
    get workroom_path
  ensure
    WorkroomRelease.define_singleton_method(:latest, original)
  end

  test 'workroom/download redirects to the latest release' do
    original = WorkroomRelease.method(:latest)
    WorkroomRelease.define_singleton_method(:latest) { RELEASE }
    get '/workroom/download'

    assert_response :found
    assert_redirected_to RELEASE[:download_url]
  ensure
    WorkroomRelease.define_singleton_method(:latest, original)
  end

  test 'workroom includes social sharing metadata' do
    visit_workroom

    assert_response :success
    assert_select 'meta[property="og:title"]',
                  content: Views::Pages::Workroom::PAGE_TITLE
    assert_select 'meta[property="og:description"]',
                  content: Views::Pages::Workroom::PAGE_DESCRIPTION
    assert_select 'meta[property="og:type"]', content: 'website'
    assert_select 'meta[property="og:url"]', content: 'http://www.example.com/workroom'
    assert_select 'meta[property="og:image"]',
                  content: 'http://www.example.com/images/workroom-social.png'
    assert_select 'meta[property="og:image:width"]', content: '1200'
    assert_select 'meta[property="og:image:height"]', content: '630'
    assert_select 'meta[property="og:image:alt"]',
                  content: Views::Pages::Workroom::SOCIAL_IMAGE_ALT

    assert_select 'meta[name="twitter:card"]', content: 'summary_large_image'
    assert_select 'meta[name="twitter:title"]',
                  content: Views::Pages::Workroom::PAGE_TITLE
    assert_select 'meta[name="twitter:description"]',
                  content: Views::Pages::Workroom::PAGE_DESCRIPTION
    assert_select 'meta[name="twitter:image"]',
                  content: 'http://www.example.com/images/workroom-social.png'
    assert_select 'meta[name="twitter:image:alt"]',
                  content: Views::Pages::Workroom::SOCIAL_IMAGE_ALT
  end

  test 'workroom links to its docs from the header and the footer' do
    visit_workroom

    assert_select '.site-header a[href="/workroom/docs"]', 'Docs'
    assert_select 'footer a[href="/workroom/docs"]', 'Docs'
  end

  test 'workroom download links resolve from the latest release' do
    visit_workroom

    assert_response :success
    assert_select '.site-header a.download[href=?]', RELEASE[:download_url],
                  text: "Download #{RELEASE[:version]}"
    assert_select 'a[data-variant="download"][href=?]', RELEASE[:download_url], count: 2
    assert_select '.download-close p', text: /is the latest release,/
  end

  # `pre` is an offered channel, so the copy follows the channel the feed states. A prerelease
  # version without a semver suffix is what separates that from guessing at the version string.
  test 'workroom download copy names a prerelease as one' do
    visit_workroom RELEASE.merge(version: 'v9.9.9', channel: 'pre')

    assert_select '.download-close p', text: /Version 9\.9\.9 is the latest prerelease,/
  end

  # The page follows the OS colour scheme rather than forcing one, and keeps a choice made in the
  # docs, whose header links here.
  test 'workroom does not force a colour scheme' do
    visit_workroom

    assert_select 'html[data-theme]', count: 0
    assert_select 'head script', text: /docs-theme/
  end

  # A first visit has no session, so the session-id nonce was empty and the CSP header carried
  # `'nonce-'`, which browsers ignore: every inline script on the public pages was blocked.
  test 'workroom inline scripts carry the nonce the CSP header allows' do
    visit_workroom

    nonce = response.headers['Content-Security-Policy'][/'nonce-([^']*)'/, 1]

    assert_predicate nonce, :present?
    assert_select 'head script[nonce=?]', nonce, text: /docs-theme/
  end

  test 'workroom says it is free and open source, linking the source' do
    visit_workroom

    assert_select '.hero .platform-note', text: /Free and open source\./
    assert_select '.hero .platform-note a[href=?]', WorkroomRelease::REPO_URL, text: 'open source'
    assert_select '.download-close p', text: /\AFree and open source\./
    assert_select 'meta[name="description"][content*=?]', 'Free and open source.'
  end

  # The requirement leads the line under the buttons, at full weight; the details follow it.
  test 'workroom states the requirements by the download' do
    visit_workroom

    assert_select '.hero .platform-note .requirements',
                  'For Macs with Apple silicon, on macOS 15 or later.'
    assert_select '.hero .platform-note', text: /later\. Version 9\.9\.9\. Free and open source\.\z/
    assert_select '.download-close p', text: /Version 9\.9\.9 is the latest release, for Macs/
    assert_select '.download-close a[href="/workroom/docs"]', 'Read the docs'
  end

  # What happens after the click, and the way in for a Mac the app does not run on.
  test 'workroom says what to do after downloading, and what to use on another Mac' do
    visit_workroom

    assert_select '.download-close .next-steps',
                  text: /\AOpen the download and drag Workroom into your Applications folder\./
    assert_select '.download-close .next-steps a[href=?]', '/workroom/docs/get-started/install',
                  text: 'workroom command-line tool'
  end

  test 'workroom footer carries the Develop with Style wordmark' do
    visit_workroom

    assert_select 'footer a.dws[href="https://developwithstyle.com"]' \
                  '[aria-label="Developed with Style"]', text: 'developed { with: style; }' do
      assert_select 'em', 'style'
    end
  end

  # Features 05 and 06 sit in the dark band, the split one with its real capture at full width.
  test 'workroom shows the side-by-side features in the dark band' do
    visit_workroom

    assert_select '.terminal-band > .feature-row', 1
    assert_select '.terminal-band > .splits', 1
    # The band opens the section; the lighter features follow it.
    assert_select '.feature-detail > .terminal-band + .feature-rows > .feature-row', 2
    assert_select '.terminal-band h3', 'A fresh copy for every task'
    assert_select '.terminal-band .splits .scene-head h3', 'Split anything'
    assert_select '.terminal-band .splits .scene-head .scene-quip',
                  'Splitsville! Splittastic! Splitoon!'
    assert_select '.terminal-band .splits .scene-head .scene-claim', /even from different projects/
  end

  # The band's two full-width scenes say what they show where a sighted reader sees it, under
  # the same head: the claim is never hidden.
  test 'workroom heads both full-width scenes with a visible claim' do
    visit_workroom

    assert_select '.terminal-band .themes .scene-head', 1
    assert_select '.terminal-band .splits .scene-head', 1
    assert_select '.scene-head .scene-claim:not(.visually-hidden)', 2
  end

  # The themes scene sits on the band between the helper map and the workrooms row, rendered
  # finished for no JavaScript or reduced motion: the Settings ▸ Themes window, wide and narrow,
  # over the field of swatches at rest, under its head. The head's title names the row, and the
  # picture is described.
  test 'workroom shows the themes scene on the band, finished' do
    visit_workroom

    assert_select '.terminal-band > .daemon + .themes + .feature-row h3',
                  'A fresh copy for every task'
    assert_select '.themes[role="group"][aria-labelledby="themes-title"]'
    assert_select '.themes .scene-head h3#themes-title', 'Hundreds of themes, a keystroke away'
    assert_select '.themes .scene-head .scene-claim', /⌘⇧K/
    assert_select '.themes-mock[role="img"][aria-label*=?]', 'Settings, on its Themes pane'
    assert_select '.tm-count-number', Views::Pages::Workroom::THEME_COUNT.to_s
    assert_select '.tm-field .tm-fs', Views::Pages::Workroom::THEME_FIELD.size
    assert_select '.tm-settings.tm-wide .tm-tile', 12
    assert_select '.tm-settings.tm-narrow .tm-tile', 6
    assert_select '.tm-settings.tm-wide text', 'Catppuccin Mocha'
    assert_select '.tm-settings.tm-wide text', '☾ Catppuccin Mocha'
    assert_select '.tm-settings.tm-wide text', 'On screen'
    assert_select '.tm-settings.tm-wide text', 'Search themes'
  end

  # The splits illustration renders finished (for no JavaScript, or reduced motion): two
  # workrooms, each with its own terminal splits, every slot on, the last step's pane focused.
  test 'workroom shows splits as workrooms, each with its own terminal splits' do
    visit_workroom

    assert_select '.terminal-band .splits[data-splits]' do |splits|
      steps = JSON.parse(splits.first['data-splits'])

      assert_equal 7, steps.size
      assert_equal 't7', steps.last['focus']
    end
    assert_select '.splits-window[role="img"][aria-label*=?]', 'Two workrooms side by side'
    assert_select '.splits-workroom', 2 do |workrooms|
      assert_equal(%w[acme-app docs-site], workrooms.map { it.at('.splits-workroom-name').text })
    end
    assert_select '.splits-workroom .splits-pane', 7
    assert_select '.splits-slot:not(.is-on)', 0
    assert_select '.splits-pane.is-focus', 1
    # The steps are in the window only: no list of them beside it.
    assert_select '.splits-steps', 0
  end

  # Persistent terminals and the daemon lead the band: the copy, what survives, and the map of
  # workroomd on every kind of host.
  test 'workroom leads the band with terminals held by workroomd on every host' do
    visit_workroom

    assert_select '.terminal-band > h2 + .daemon' do
      assert_select 'h3', 'Your terminals keep running, wherever they are'
      assert_select '.daemon-survives h4', 4
      assert_select '.daemon-map .daemon-hosts > li', 4 do |hosts|
        assert_equal(['This Mac', 'A container', 'A cloud machine', 'Your own server'],
                     hosts.map { it.at('p').text })
      end
      assert_select '.daemon-map .daemon-process > .daemon-helper', count: 4, text: 'helper'
    end
  end

  # The failed-command mock-up keeps each action whole, so a narrow screen never splits one.
  test 'workroom renders the failed command with its reason, fix and actions' do
    visit_workroom

    assert_select '.feature-mock' do
      assert_select '.mock-reason', /never installed in this workroom\.\z/
      assert_select '.mock-fix > span:first-child', '→ bundle install'
      assert_select '.mock-action', 2 do |actions|
        assert_equal(['[ Insert ]', '[ Investigate ]'], actions.map(&:text))
      end
    end
  end

  # The two light rows are both about agents, so they sit under a heading of their own.
  test 'workroom groups the agent features under their own heading' do
    visit_workroom

    assert_select 'section.feature-rows[aria-labelledby="agents-title"]' do
      assert_select 'h2#agents-title', 'Made for working with agents'
      assert_select 'h2 + .feature-row h3', 'When a command fails, it tells you why'
    end
  end

  # The philosophy is the band's heading, so the evidence follows the claim straight away; no
  # separate statement sits between the hero and the band.
  test 'workroom opens the band with the philosophy as its heading' do
    visit_workroom

    assert_select '.terminal-band > h2#feature-detail-title:first-child',
                  text: /So Workroom is built around it\.\z/
    assert_select '.philosophy', 0
  end

  # A fresh copy for every task, as a pseudo UI: your checkout, then each workroom on its own
  # branch, and a row for the next. Rendered finished: the newest workroom added and in use.
  test 'workroom shows a project and its workrooms, each on its own branch' do
    visit_workroom

    assert_select '.terminal-band .workrooms-mock[role="img"][aria-label*=?]', 'own branch' do
      assert_select '.wm-root .wm-branch', 'main'
      assert_select '.wm-row:not(.wm-root):not(.wm-new) .wm-branch', 4 do |branches|
        assert(branches.all? { it.text.start_with?('workroom/') })
      end
      assert_select '.wm-row.is-focus', 1
      assert_select '.wm-row.wm-added.is-focus .wm-name', 'add-dark-mode'
      assert_select '.wm-new .wm-name', 'New workroom'
    end
  end

  # The agent's usage as a pseudo UI, rendered at its end: the session past its pace, the week
  # inside it, and the footer's summary with the deficit.
  test 'workroom shows agent usage as meters against their pace' do
    visit_workroom

    assert_select '.usage-mock[role="img"][data-usage-mock]' do
      assert_select '.um-meter[data-meter="session"][data-state="deficit"]' do
        assert_select '.um-title', 'Session 94% used'
        assert_select '.um-reset', 'Resets in 33m'
        assert_select '.um-delta', '5% in deficit'
        assert_select 'rect.um-fill[width="94"]'
      end
      assert_select '.um-meter[data-meter="weekly"][data-state="reserve"]' do
        assert_select '.um-title', 'Weekly 26% used'
        assert_select '.um-reset', 'Resets in 4d 6h'
        assert_select '.um-delta', '13% in reserve'
      end
      assert_select '.um-footer', text: 'Claude · 5h 94% (+5%) · wk 26%'
    end
  end

  test 'workroom defines a workroom right under the hero' do
    visit_workroom

    assert_select '.hero + .definition dfn', 'workroom'
    assert_select '.definition', text: /your own copy of a project for one task/
  end

  test 'workroom groups the extras and numbers no sections' do
    visit_workroom

    assert_select '.also-groups > div', 3 do |groups|
      assert_equal(['Review and ship', 'Keep up with your agents', 'Run the project'],
                   groups.map { it.at('h3').text })
    end
    assert_select '.also-groups li', 6
    assert_select '.feature-index', 0
    assert_no_match(%r{\d\d / \d\d}, response.body)
  end

  # The hero video loops, so anyone must be able to stop it (WCAG 2.2.2), not only readers who
  # set reduced motion.
  test 'workroom gives the hero video a pause control' do
    visit_workroom

    assert_select '.product-shot button.video-toggle[type="button"][aria-label="Pause video"]' do
      assert_select 'svg.icon-pause'
      assert_select 'svg.icon-play'
    end
  end

  test 'workroom footer links to the repo and its changelog' do
    visit_workroom

    assert_select 'footer a[href=?]', WorkroomRelease::REPO_URL, text: 'GitHub'
    assert_select 'footer', text: /Workroom by Codaset/
    assert_select 'footer a[href=?]', "#{WorkroomRelease::REPO_URL}/releases", text: 'Changelog'
  end
end
