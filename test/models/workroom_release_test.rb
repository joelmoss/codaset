# frozen_string_literal: true

require 'test_helper'

class WorkroomReleaseTest < ActiveSupport::TestCase
  SPARKLE_NS = 'http://www.andymatuschak.org/xml-namespaces/sparkle'
  DOWNLOAD_PREFIX = WorkroomRelease::DOWNLOAD_PREFIX

  # The `latest` tests share one cache key. The test store is :null_store, so `fetch` is a
  # pass-through today and they can't see each other — clear anyway, so enabling a real store
  # here can't turn them into an order-dependent puzzle.
  setup { Rails.cache.clear }

  # `default_ns:` declares an `xmlns` on the root, which is legal RSS and changes how unprefixed
  # element lookups resolve.
  def appcast(*items, default_ns: nil)
    <<~XML
      <?xml version="1.0" encoding="utf-8"?>
      <rss version="2.0" xmlns:sparkle="#{SPARKLE_NS}"#{%( xmlns="#{default_ns}") if default_ns}>
        <channel>
          <title>Workroom</title>
          #{items.join("\n")}
        </channel>
      </rss>
    XML
  end

  # `deltas:` reproduces Sparkle's delta block, which carries its own <enclosure> and is
  # published BEFORE the installer's, so a descendant-scoped lookup finds the patch first.
  def item(version:, channel: nil, deltas: nil,
           url: "#{DOWNLOAD_PREFIX}v#{version}/workroom-macos-app_#{version}.dmg")
    <<~XML
      <item>
        <title>Workroom #{version}</title>
        <sparkle:shortVersionString>#{version}</sparkle:shortVersionString>
        #{"<sparkle:channel>#{channel}</sparkle:channel>" if channel}
        #{%(<sparkle:deltas><enclosure url="#{deltas}" length="1" /></sparkle:deltas>) if deltas}
        <enclosure url="#{url}" length="1" />
      </item>
    XML
  end

  # Fakes the `URI.parse(...).open(open_timeout:, read_timeout:, &:read)` chain in
  # `from_appcast` so `WorkroomRelease.latest` can be exercised end to end without a real
  # network call. Stubbing `URI.parse` (rather than the private `from_appcast`) keeps that
  # composition itself under test.
  Feed = Struct.new(:body) do
    def open(**) = yield StringIO.new(body)
  end

  # An unreachable host, without depending on a real socket being refused quickly.
  Unreachable = Struct.new(:error) do
    def open(**) = raise(error)
  end

  # `minitest/mock`'s `stub` isn't in the bundle (minitest 6 split it into its own gem), so this
  # swaps `URI.parse` by hand and restores the original method afterwards.
  def stub_uri_parse(result)
    original = URI.method(:parse)
    URI.define_singleton_method(:parse) { |*| result }
    yield
  ensure
    URI.define_singleton_method(:parse, original)
  end

  test 'picks the newest offerable item, skipping nightlies' do
    release = WorkroomRelease.parse appcast(
      item(version: '2.0.0-nightly.764', channel: 'nightly'),
      item(version: '2.0.0-rc.1', channel: 'pre'),
      item(version: '1.3.0')
    )

    assert_equal 'v2.0.0-rc.1', release[:version]
    assert_equal "#{DOWNLOAD_PREFIX}v2.0.0-rc.1/workroom-macos-app_2.0.0-rc.1.dmg",
                 release[:download_url]
  end

  # Sparkle's default channel is the absence of a <sparkle:channel> element, which is how
  # workroom's appcast script publishes stable builds.
  test 'offers untagged stable items' do
    release = WorkroomRelease.parse appcast(item(version: '2.0.0'))

    assert_equal 'v2.0.0', release[:version]
  end

  test 'returns nil when the feed lists nothing offerable' do
    assert_nil WorkroomRelease.parse appcast(item(version: '2.0.0-nightly.764', channel: 'nightly'))
    assert_nil WorkroomRelease.parse appcast
  end

  test 'returns nil when the offerable item has no version' do
    assert_nil WorkroomRelease.parse appcast(item(version: ''))
  end

  test 'returns nil when the offerable item has no enclosure url' do
    assert_nil WorkroomRelease.parse appcast(item(version: '2.0.0', url: ''))
  end

  # The feed names the binary the download button points at, so an item is only offerable if that
  # binary is one of workroom's own release assets.
  test 'rejects an enclosure url outside the release download path' do
    assert_nil WorkroomRelease.parse appcast(
      item(version: '2.0.0', url: 'https://evil.example/workroom-macos-app_2.0.0.dmg')
    )
    assert_nil WorkroomRelease.parse appcast(
      item(version: '2.0.0', url: 'javascript:alert(1)')
    )
  end

  # `..` survives a prefix check and the browser normalises it away before the request, so the
  # href would resolve somewhere else on github.com entirely.
  test 'rejects an enclosure url that climbs out of the release download path' do
    assert_nil WorkroomRelease.parse appcast(
      item(version: '2.0.0', url: "#{DOWNLOAD_PREFIX}../../../other/repo/app.dmg")
    )
  end

  # Checksums, CLI tarballs and the appcast itself are all release assets under the same prefix.
  test 'rejects a release asset that is not an installer' do
    assert_nil WorkroomRelease.parse appcast(
      item(version: '2.0.0', url: "#{DOWNLOAD_PREFIX}v2.0.0/checksums.txt")
    )
    assert_nil WorkroomRelease.parse appcast(item(version: '2.0.0', url: WorkroomRelease::FEED_URL))
  end

  # A default xmlns is legal RSS, and under it an unprefixed xpath step matches nothing — which
  # would make every item unofferable and silently pin FALLBACK.
  test 'offers items from a feed that declares a default namespace' do
    release = WorkroomRelease.parse appcast(item(version: '2.0.0'),
                                            default_ns: 'http://backend.userland.com/rss2')

    assert_equal "#{DOWNLOAD_PREFIX}v2.0.0/workroom-macos-app_2.0.0.dmg", release[:download_url]
  end

  # The channel comes from the feed, not from the shape of the version string.
  test 'reports the channel the feed states' do
    assert_nil WorkroomRelease.parse(appcast(item(version: '2.0.0')))[:channel]

    pre = WorkroomRelease.parse appcast(item(version: '2.1.0', channel: 'pre'))

    assert_equal 'pre', pre[:channel]
  end

  # Sparkle publishes delta patches as their own <enclosure> inside <sparkle:deltas>, ahead of the
  # installer's. Offering one would hand a visitor a patch file instead of an app.
  test 'ignores a delta enclosure and offers the installer' do
    release = WorkroomRelease.parse appcast(
      item(version: '2.0.0', deltas: "#{DOWNLOAD_PREFIX}v2.0.0/workroom_1.3.0-2.0.0.delta")
    )

    assert_equal "#{DOWNLOAD_PREFIX}v2.0.0/workroom-macos-app_2.0.0.dmg", release[:download_url]
  end

  # An empty element is not the same as an absent one, but both mean Sparkle's default channel.
  test 'offers an item whose channel element is present but empty' do
    release = WorkroomRelease.parse appcast(item(version: '2.0.0', channel: ''))

    assert_equal 'v2.0.0', release[:version]
  end

  # Items are newest-first, so the newest one being unusable must not hide the rest of the feed.
  test 'skips an incomplete item rather than hiding the ones behind it' do
    release = WorkroomRelease.parse appcast(
      item(version: '2.1.0', url: ''),
      item(version: '2.0.0')
    )

    assert_equal 'v2.0.0', release[:version]
  end

  # Sparkle's convention is an unprefixed shortVersionString, but the normalization should be
  # idempotent if an item is ever published with one anyway.
  test 'normalizes a version that already carries a v prefix' do
    release = WorkroomRelease.parse appcast(item(version: 'v2.0.0'))

    assert_equal 'v2.0.0', release[:version]
  end

  test 'falls back when the feed is unreachable' do
    stub_uri_parse Unreachable.new(Errno::ECONNREFUSED) do
      assert_equal WorkroomRelease::FALLBACK, WorkroomRelease.latest
    end
  end

  test 'returns the parsed release when the appcast is reachable' do
    feed = Feed.new(appcast(item(version: '9.9.9')))

    stub_uri_parse feed do
      assert_equal 'v9.9.9', WorkroomRelease.latest[:version]
    end
  end

  test 'falls back when the appcast is reachable but has nothing offerable' do
    feed = Feed.new(appcast(item(version: '2.0.0-nightly.1', channel: 'nightly')))

    stub_uri_parse feed do
      assert_equal WorkroomRelease::FALLBACK, WorkroomRelease.latest
    end
  end
end
