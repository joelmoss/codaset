# frozen_string_literal: true

module Broker
  # Creating, enrolling and cancelling grants, and the Mac's read-only base-clone token.
  #
  # Grant creation checks the App first (eng R24): a user token cannot see a private repository
  # outside the App's installation, so asking GitHub as the user first would turn "the App is not
  # installed" into a meaningless 404. Then the user's push check gives the repository's ID, and
  # the coverage check confirms the installation covers that ID (eng R29).
  module Grants
    # GitHub's owner and repository name rules.
    FULL_NAME = %r{\A[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})/[A-Za-z0-9._-]{1,100}\z}

    class << self
      def create!(device:, full_name:, workroom_id:)
        validate!(full_name, workroom_id)
        installation_id = installation_for!(full_name)
        repository = user_repository!(device.user, full_name, need: :push)
        ensure_covered!(installation_id, repository)

        # Under the device's lock, which `Device#remove!` holds while it cancels the Mac's grants:
        # a Mac cut off while the GitHub checks above ran gets no grant.
        grant, code = device.with_lock do
          raise Refusal, :unknown_key if device.removed?

          WorkroomGrant.create_with_code!(
            user: device.user, device:, workroom_id:, repository_id: repository[:id],
            repository_full_name: repository[:full_name], installation_id:
          )
        end
        BrokerEvent.record!('grant.created', user_id: grant.user_id, device_id: device.id,
                                             workroom_grant_id: grant.id)
        [grant, code]
      end

      # Redeems an enrolment code with the agent's freshly generated key. The code works once,
      # before it expires, and only for the workroom it was made for.
      def enrol!(code:, workroom_id:, proof:, now: Time.current)
        grant = WorkroomGrant.find_by(enrolment_code_digest: WorkroomGrant.digest(code))
        raise Refusal, :invalid_code if grant.nil?

        refusal = grant.with_lock do
          enrolment_refusal(grant, workroom_id, now) || enrol(grant, proof, now)
        end
        raise refusal if refusal.is_a?(Refusal)

        grant
      rescue ActiveRecord::RecordNotUnique
        # The same key enrolling with two codes at once: the unique thumbprint index decides.
        raise Refusal.new(:invalid_request, 'This key is already enrolled')
      end

      def cancel!(user:, grant_id:, now: Time.current)
        grant = user.workroom_grants.find_by(id: grant_id)
        raise Refusal, :not_found if grant.nil?

        grant.with_lock do
          grant.transition!('cancelled', 'workroom_destroyed', now:) if !grant.ended?
        end
        grant
      end

      # A read-only token for cloning a base machine while the Mac is awake. Not stored: it cannot
      # be revoked by a Mac removal and lives out its hour (a stated limit).
      def base_clone_token!(device:, full_name:)
        validate!(full_name)
        installation_id = installation_for!(full_name)
        repository = user_repository!(device.user, full_name, need: :pull)
        GithubApp.installation_token(installation_id, repository[:id],
                                     permissions: { contents: 'read' })
      rescue GithubApp::NotFound, GithubApp::NotCovered
        raise Refusal.app_not_installed(full_name)
      rescue GithubApp::IpAllowList
        raise Refusal, :ip_allow_list
      rescue GithubApp::Error
        raise Refusal, :github_unavailable
      end

      # The user's current GitHub token, or a sign_in_required refusal (which also suspends their
      # grants: nothing can re-check until they sign in).
      def user_token!(user)
        identity = user.github_identity
        raise Refusal, :sign_in_required if identity.nil?

        generation = identity.token_generation
        GithubApp.user_token_for(identity)
      rescue GithubApp::RefreshRejected
        SuspendUserGrantsJob.perform_later(user.id, generation)
        raise Refusal, :sign_in_required
      rescue GithubApp::Error
        raise Refusal, :github_unavailable
      end

      private

        def validate!(full_name, workroom_id = :skip)
          if !FULL_NAME.match?(full_name.to_s)
            raise Refusal.new(:invalid_request,
                              'repository must be owner/name')
          end
          return if workroom_id == :skip
          return if workroom_id.to_s.match?(/\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/)

          raise Refusal.new(:invalid_request, 'workroom_id must be a UUID')
        end

        def installation_for!(full_name)
          GithubApp.installation_id_for(full_name)
        rescue GithubApp::NotFound
          raise Refusal.app_not_installed(full_name)
        rescue GithubApp::IpAllowList
          raise Refusal, :ip_allow_list
        rescue GithubApp::Error
          raise Refusal, :github_unavailable
        end

        def user_repository!(user, full_name, need:)
          repository = GithubApp.user_repository_by_name(user_token!(user), full_name)
          return repository if repository[need]

          raise Refusal, need == :push ? :no_push_access : :no_read_access
        rescue GithubApp::NotFound
          raise Refusal, need == :push ? :no_push_access : :no_read_access
        rescue GithubApp::Unauthorized
          raise Refusal, :sign_in_required
        rescue GithubApp::IpAllowList
          raise Refusal, :ip_allow_list
        rescue GithubApp::Error
          raise Refusal, :github_unavailable
        end

        def ensure_covered!(installation_id, repository)
          return if GithubApp.coverage(installation_id, repository[:id]) == :covered

          raise Refusal.app_not_installed(repository[:full_name])
        rescue GithubApp::IpAllowList
          raise Refusal, :ip_allow_list
        rescue GithubApp::Error
          raise Refusal, :github_unavailable
        end

        def enrolment_refusal(grant, workroom_id, now)
          return Refusal.new(:invalid_code) if !grant.pending?

          if grant.enrolment_code_expired?(now)
            grant.transition!('cancelled', 'code_expired', now:)
            return Refusal.new(:invalid_code, 'The enrolment code has expired')
          end
          return if grant.workroom_id == workroom_id.to_s

          Refusal.new(:invalid_code, 'The enrolment code belongs to another workroom')
        end

        def enrol(grant, proof, now)
          grant.update!(agent_jwk: proof.jwk, agent_jwk_thumbprint: proof.thumbprint,
                        enrolled_at: now, enrolment_code_expires_at: now)
          grant.transition!('live', now:)
          nil
        end
    end
  end
end
