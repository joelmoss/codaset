# frozen_string_literal: true

module Seeds
  # One resolver per replacement. Shortcut mention names can change or be reused, so only
  # the configured member ID identifies the operator there.
  class Source::People
    def initialize(operator:, github_login:, shortcut_member_id:,
                   access: PrivateAccess.current || PrivateAccess.new(ENV))
      if access.revoked?(operator.email_address)
        raise ArgumentError, 'operator must be on the private access allowlist'
      end
      if github_login.blank? || shortcut_member_id.blank?
        raise ArgumentError, 'both operator identities are required'
      end
      if !github_login.match?(/\A[\w.-]+\z/) || github_login.casecmp?('ghost')
        raise ArgumentError, 'expected a GitHub user login'
      end

      @operator = operator
      @identities = { 'github' => github_login.downcase, 'shortcut' => shortcut_member_id }
      @contributors = {}
    end

    def call(provider, person)
      identity = provider == 'github' ? person&.downcase : person&.fetch('id')
      return @operator if identity == @identities.fetch(provider)

      @contributors[[provider, identity]] ||= begin
        label = provider == 'github' ? github_label(identity) : member_label(person, identity)
        User.find_or_create_by!(email_address: "#{label}@#{provider}.invalid")
      end
    end

    private

      def github_label(login)
        return 'unknown+author' if login.blank?
        return "#{login.delete_prefix('app/')}+bot" if login.start_with?('app/')

        login.sub(/\[bot\]\z/, '+bot')
      end

      def member_label(person, id)
        return 'unknown' if id.blank?
        raise ArgumentError, 'invalid member ID' if !id.match?(/\A[a-z0-9-]+\z/i)

        handle = person['handle'].to_s.parameterize.presence || 'member'
        "#{handle.first(26)}+#{id}"
      end
  end
end
