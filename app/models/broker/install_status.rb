# frozen_string_literal: true

module Broker
  # "Is this repository ready for remote workrooms?" for a signed-in user, on codaset.dev or from
  # the Mac (CEO E4 as amended by eng R29, R31, R34 and design D12).
  #
  # Ready only when the App covers the repository by ID and the user can push to it. Every other
  # protected "no" gives the one identical `not_available`, so the answer reveals nothing about a
  # private repository to someone who cannot see it. The user's own pending install request for the
  # repository's owner shows as `requested`; other people's requests are never shown. Transient
  # failures say so rather than posing as "not installed".
  class InstallStatus
    Result = Data.define(:status, :repository, :requested_at) do
      def self.of(status, repository, requested_at = nil) = new(status:, repository:, requested_at:)
    end

    REQUESTS_TTL = 5.minutes

    def self.check(user:, full_name:) = new(user, full_name).check

    def initialize(user, full_name)
      @user = user
      @full_name = full_name.to_s.strip
    end

    def check
      return result(:bad_input) if !Grants::FULL_NAME.match?(@full_name)

      installation_id = GithubApp.installation_id_for(@full_name)
      repository = GithubApp.user_repository_by_name(Grants.user_token!(@user), @full_name)
      return not_available if !repository[:push]

      covered = GithubApp.coverage(installation_id, repository[:id]) == :covered
      covered ? result(:ready) : not_available
    rescue GithubApp::NotFound, GithubApp::Unauthorized
      not_available
    rescue GithubApp::IpAllowList
      result(:ip_allow_list)
    rescue GithubApp::Error
      result(:github_unavailable)
    rescue Refusal => e
      result(e.code == :sign_in_required ? :sign_in_required : :github_unavailable)
    end

    private

      def result(status, requested_at = nil) = Result.of(status, @full_name, requested_at)

      def not_available
        requested_at = own_request_at
        requested_at ? result(:requested, requested_at) : result(:not_available)
      end

      # The user's own pending install request for the repository's owner, from GitHub's list of
      # the App's pending requests (cached for five minutes).
      def own_request_at
        github_user_id = @user.github_identity&.github_user_id
        return if github_user_id.nil?

        owner = @full_name.split('/').first.downcase
        request = installation_requests.find do |candidate|
          candidate[:account_login] == owner && candidate[:requester_id] == github_user_id
        end
        request && Time.zone.parse(request[:created_at].to_s)
      rescue GithubApp::Error
        nil
      end

      def installation_requests
        Broker.cache.fetch('broker:installation_requests', expires_in: REQUESTS_TTL) do
          GithubApp.installation_requests
        end
      end
  end
end
