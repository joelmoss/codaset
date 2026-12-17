# frozen_string_literal: true

module Seeds
  # One registry across all inputs: a Shortcut story might appear on both workflows. Comments
  # belong to the provider's scope too, so moving one to another ticket cannot mask a duplicate.
  class Source::Identities
    def initialize
      @tickets = Set.new
      @comments = Set.new
    end

    def check!(config, data)
      provider = config.fetch('provider')
      field = { 'github' => 'repo', 'shortcut' => 'workspace' }.fetch(provider)
      scope = config.fetch(field)
      if scope.blank? || data.fetch('source').values_at('provider', 'name') != [provider, scope]
        raise ArgumentError, 'unexpected source'
      end

      key = [provider, scope.downcase]
      data.fetch('tickets').each do |ticket|
        id = ticket.fetch('external_id').to_s
        raise ArgumentError, 'invalid ticket ID' if !id.match?(/\A[1-9]\d*\z/)
        raise ArgumentError, 'duplicate ticket' if !@tickets.add?([*key, id])

        check_url!(provider, scope, id, ticket.fetch('url'))
        ticket.fetch('comments').each { check_comment!(key, it.fetch('external_id')) }
      end
    end

    private

      def check_url!(provider, scope, id, url)
        return if provider == 'github' && url == "https://github.com/#{scope}/issues/#{id}"

        if provider == 'shortcut'
          base = "https://app.shortcut.com/#{scope}/story/#{id}"
          return if url == base || url.start_with?("#{base}/")
        end

        raise ArgumentError, 'unexpected ticket URL'
      end

      def check_comment!(key, id)
        text = id.is_a?(String) && id.present? && id.strip == id
        raise ArgumentError, 'invalid comment ID' if !text && !(id.is_a?(Integer) && id.positive?)
        raise ArgumentError, 'duplicate comment' if !@comments.add?([*key, id.to_s])
      end
  end
end
