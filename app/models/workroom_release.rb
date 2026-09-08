# frozen_string_literal: true

require 'open-uri'

# Latest downloadable Workroom release — `{ version:, download_url: }` — read from the Sparkle
# appcast that Workroom's own updater subscribes to (`SUFeedURL` in workroom's
# `macapp/project.yml`). The feed is the source of truth for channel semantics, so nothing here
# parses tags: items are newest-first, each carries its exact `.dmg` in `<enclosure url>`, and
# channel membership follows Sparkle's convention — stable builds ship untagged, prereleases and
# nightlies carry an explicit `<sparkle:channel>`.
#
# We offer the updater's `pre` floor (prereleases plus GA) and skip nightlies, so the site tracks
# whatever is newest on that channel with no manual bump. GitHub's `/releases/latest` API is no use
# for this — it skips prereleases, so it still reports v1.3.0.
#
# Cached for an hour. Any failure — feed unreachable, malformed, no offerable item — falls back to
# FALLBACK so the download link always resolves. Bump that constant occasionally so a long feed
# outage doesn't strand visitors on an ancient build.
module WorkroomRelease
  FEED_URL = 'https://github.com/joelmoss/workroom/releases/download/appcast/appcast.xml'
  CACHE_KEY = 'workroom/latest_release'
  CACHE_TTL = 1.hour
  TIMEOUT = 5

  # Channels the site offers. `nil` is Sparkle's default (untagged) channel, i.e. stable.
  OFFERED_CHANNELS = [nil, 'pre'].freeze

  FALLBACK = {
    version: 'v2.0.0-rc.1',
    download_url: 'https://github.com/joelmoss/workroom/releases/download/v2.0.0-rc.1/' \
                  'workroom-macos-app_2.0.0-rc.1.dmg'
  }.freeze

  class << self
    def latest = Rails.cache.fetch(CACHE_KEY, expires_in: CACHE_TTL) { from_appcast || FALLBACK }

    # Newest offerable item in an appcast document, or nil if the feed lists none. Public so it can
    # be exercised without hitting the network.
    def parse(xml)
      item = Nokogiri::XML(xml).css('item').find do |candidate|
        OFFERED_CHANNELS.include?(candidate.at_xpath('sparkle:channel')&.text)
      end
      return if item.nil?

      version = item.at_xpath('sparkle:shortVersionString')&.text
      url = item.at_css('enclosure')&.attr('url')
      return if version.blank? || url.blank?

      { version: "v#{version.delete_prefix('v')}", download_url: url }
    end

    private

      def from_appcast
        parse URI.parse(FEED_URL).open(open_timeout: TIMEOUT, read_timeout: TIMEOUT, &:read)
      rescue StandardError => e
        Rails.error.report(e, handled: true, context: { feed_url: FEED_URL })
        nil
      end
  end
end
