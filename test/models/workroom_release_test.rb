# frozen_string_literal: true

require 'test_helper'

class WorkroomReleaseTest < ActiveSupport::TestCase
  include ActiveSupport::Testing::ConstantStubbing

  SPARKLE_NS = 'http://www.andymatuschak.org/xml-namespaces/sparkle'

  def appcast(*items)
    <<~XML
      <?xml version="1.0" encoding="utf-8"?>
      <rss version="2.0" xmlns:sparkle="#{SPARKLE_NS}">
        <channel>
          <title>Workroom</title>
          #{items.join("\n")}
        </channel>
      </rss>
    XML
  end

  def item(version:, channel: nil)
    <<~XML
      <item>
        <title>Workroom #{version}</title>
        <sparkle:shortVersionString>#{version}</sparkle:shortVersionString>
        #{"<sparkle:channel>#{channel}</sparkle:channel>" if channel}
        <enclosure url="https://example.com/workroom_#{version}.dmg" length="1" />
      </item>
    XML
  end

  test 'picks the newest offerable item, skipping nightlies' do
    release = WorkroomRelease.parse appcast(
      item(version: '2.0.0-nightly.764', channel: 'nightly'),
      item(version: '2.0.0-rc.1', channel: 'pre'),
      item(version: '1.3.0')
    )

    assert_equal 'v2.0.0-rc.1', release[:version]
    assert_equal 'https://example.com/workroom_2.0.0-rc.1.dmg', release[:download_url]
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

  test 'falls back when the feed is unreachable' do
    stub_const WorkroomRelease, :FEED_URL, 'http://127.0.0.1:1/appcast.xml' do
      assert_equal WorkroomRelease::FALLBACK, WorkroomRelease.latest
    end
  end
end
