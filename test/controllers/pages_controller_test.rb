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

    assert_select '.broadcast-header a.header-docs[href="/workroom/docs"]', 'Docs'
    assert_select 'footer a[href="/workroom/docs"]', 'Docs'
  end

  test 'workroom download links resolve from the latest release' do
    visit_workroom

    assert_response :success
    assert_select 'a.header-download[href=?]', RELEASE[:download_url],
                  text: "Download #{RELEASE[:version]}"
    assert_select 'a.button-primary[href=?]', RELEASE[:download_url]
    assert_select '.download-close p', text: /the latest release,/
  end

  # `pre` is an offered channel, so the copy follows the channel the feed states. A prerelease
  # version without a semver suffix is what separates that from guessing at the version string.
  test 'workroom download copy names a prerelease as one' do
    visit_workroom RELEASE.merge(version: 'v9.9.9', channel: 'pre')

    assert_select '.download-close p', text: /Download v9\.9\.9, the latest prerelease,/
  end

  test 'workroom footer links to the repo and its changelog' do
    visit_workroom

    assert_select 'footer a[href=?]', WorkroomRelease::REPO_URL, text: 'GitHub'
    assert_select 'footer a[href=?]', "#{WorkroomRelease::REPO_URL}/releases", text: 'Changelog'
  end
end
