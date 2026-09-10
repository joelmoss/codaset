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
  REPO_URL = 'https://github.com/joelmoss/workroom'

  # Every release asset — the appcast itself included — lives under this prefix, so it doubles as
  # the allowlist for URLs the feed hands us. See `offer`.
  DOWNLOAD_PREFIX = "#{REPO_URL}/releases/download/".freeze

  FEED_URL = "#{DOWNLOAD_PREFIX}appcast/appcast.xml".freeze
  CACHE_KEY = 'workroom/latest_release'
  CACHE_TTL = 1.hour

  # On expiry one request refreshes while the rest are served the stale entry, so an hourly
  # expiry can't put every concurrent render on its own blocking fetch.
  RACE_TTL = 10.seconds

  TIMEOUT = 5

  # Channels the site offers. `nil` is Sparkle's default (untagged) channel, i.e. stable.
  OFFERED_CHANNELS = [nil, 'pre'].freeze

  FALLBACK = {
    version: 'v2.0.0',
    download_url: "#{DOWNLOAD_PREFIX}v2.0.0/workroom-macos-app_2.0.0.dmg",
    channel: nil
  }.freeze

  class << self
    def latest
      Rails.cache.fetch(CACHE_KEY, expires_in: CACHE_TTL, race_condition_ttl: RACE_TTL) do
        from_appcast || FALLBACK
      end
    rescue StandardError => e
      # The docstring promises the link always resolves, and `fetch` itself is outside the only
      # rescue below: production inherits a per-container file store, whose writes raise on a
      # read-only app root. Degrade to reading the feed directly rather than 500ing the page.
      Rails.logger.warn "Workroom release cache unavailable (#{e.class}: #{e.message})"
      from_appcast || FALLBACK
    end

    # Newest offerable release in an appcast document, or nil if the feed lists none. Public so it
    # can be exercised without hitting the network.
    def parse(xml) = Nokogiri::XML(xml).css('item').lazy.filter_map { offer(it) }.first

    private

      # What an appcast item offers us, or nil when it names a channel we don't offer or doesn't
      # describe a usable download. Items are newest-first, so the first one to survive this is
      # the newest release we can offer — a skipped item must not hide the good ones behind it.
      def offer(item)
        # An empty `<sparkle:channel/>` reads as '', which is not Sparkle's untagged default, so
        # normalise it back to nil rather than treating the release as being on a nameless channel.
        channel = item.at_xpath('sparkle:channel')&.text.presence
        return if OFFERED_CHANNELS.exclude?(channel)

        version = item.at_xpath('sparkle:shortVersionString')&.text
        # `> enclosure`, because Sparkle nests delta patches in their own `<sparkle:deltas>` block
        # and a descendant match offers a `.delta` patch instead of the installer. CSS rather than
        # xpath so it keeps working if the feed ever declares a default xmlns, under which an
        # unprefixed xpath step matches nothing and every item would silently stop being offerable.
        url = item.at_css('> enclosure')&.attr('url')
        return if version.blank? || !offerable_url?(url)

        { version: "v#{version.delete_prefix('v')}", download_url: url, channel: }
      end

      # This URL becomes the href on the site's download button, so only accept workroom's own
      # installers: under the release download prefix, not climbing back out of it with `..`
      # (browsers normalise those before the request), and an app rather than a checksums file,
      # a CLI tarball, or the appcast itself — all of which also live under that prefix.
      def offerable_url?(url)
        url&.start_with?(DOWNLOAD_PREFIX) && url.exclude?('..') && url.end_with?('.dmg')
      end

      def from_appcast
        parse URI.parse(FEED_URL).open(open_timeout: TIMEOUT, read_timeout: TIMEOUT, &:read)
      rescue StandardError => e
        # `Rails.error.report` has no subscriber in this app, so log too — otherwise every feed
        # failure, and the stale FALLBACK it serves for an hour, is completely invisible.
        Rails.logger.warn "Workroom appcast unavailable (#{e.class}: #{e.message})"
        Rails.error.report(e, handled: true, context: { feed_url: FEED_URL })
        nil
      end
  end
end
