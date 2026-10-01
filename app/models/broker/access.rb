# frozen_string_literal: true

module Broker
  # The rules that decide whether a grant may mint, and what happens to it when GitHub says no.
  #
  # Every mint re-checks, with the user's own token, that they may still push to the repository
  # (eng R14 as amended by D15, D22, CEO E8, eng R29, R33, CEO X4):
  #
  #   user token dead (401 twice, or bad_refresh_token) -> suspend all the user's grants (sign_in)
  #   push: false                                       -> withdraw (no_push_access)
  #   404 -> coverage check: App gone or not covering   -> suspend (app_not_installed)
  #                          App still covers it        -> withdraw (no_push_access)
  #   SAML 403, 429, 5xx, timeouts                      -> keep the last answer and mint
  #   IP allow list 403                                 -> refuse (ip_allow_list), state unchanged
  #
  # Suspending every grant of a user takes their locks in ID order, and a mint already holds one
  # grant's lock, so a mint never suspends the user inline: it enqueues `SuspendUserGrantsJob`
  # after its transaction, carrying the identity's token generation so the job does nothing if the
  # user has signed in since (eng R21, CEO X2).
  module Access
    Minted = Data.define(:token, :expires_at)

    class << self
      # Mints a token for an enrolled agent's grant. Raises Refusal on every "no". State changes
      # commit before the refusal is raised: the grant's lock is released first, so a withdrawal
      # or suspension is never rolled back by the refusal that reports it.
      def mint!(grant, now: Time.current)
        suspend_user = nil
        # Unlocked first, so an ended or pending grant never touches the user's token; checked
        # again under the lock below.
        refusal = refusal_for_state(grant)
        raise refusal if refusal

        credentials = user_token(grant)
        result = grant.with_lock do
          next refusal_for_state(grant) if refusal_for_state(grant)

          outcome = recheck(grant, credentials)
          suspend_user = outcome[:suspend_user]
          apply(grant, outcome, now:) || issue(grant, now:)
        end
        raise result if result.is_a?(Refusal)

        housekeeping!(now)
        result
      ensure
        enqueue_user_suspension(grant.user_id, suspend_user) if suspend_user
      end

      # The user's GitHub token for a re-check: `[identity, token]`, or the outcome hash to apply
      # when there is none. Called before taking the grant's lock: a refresh holds the identity's
      # row lock (single-flight, eng R6), and inside the grant's transaction that lock, with its
      # 5 s lock_timeout, would last until the mint commits and stall the user's other mints.
      def user_token(grant)
        identity = grant.user.github_identity
        return { refuse: :sign_in_required } if identity.nil?

        generation = identity.token_generation
        [identity, GithubApp.user_token_for(identity)]
      rescue GithubApp::RefreshRejected
        { suspend_user: generation, refuse: :sign_in_required }
      rescue GithubApp::Unauthorized
        { suspend_user: identity.reload.token_generation, refuse: :sign_in_required }
      rescue GithubApp::Error
        { keep: true }
      end

      # The re-check alone, with `credentials` from `user_token`. Returns an outcome hash:
      # { ok: }, { keep: }, { withdraw: reason }, { suspend: reason } or { refuse: code }, plus
      # `suspend_user: generation` when the user's GitHub access is dead. Callers hold the grant's
      # lock.
      def recheck(grant, credentials)
        return credentials if credentials.is_a?(Hash)

        identity, token = credentials
        push_check(grant, identity, token)
      end

      # Moves a grant per a re-check outcome. Returns the Refusal to report, or nil when the grant
      # may mint.
      def apply(grant, outcome, now: Time.current)
        case outcome
        in { ok: true }
          grant.update!(push_checked_at: now)
          grant.transition!('live', now:) if grant.suspended?
          nil
        in { keep: true }
          if app_suspended?(grant)
            Refusal.app_not_installed(grant.repository_full_name)
          elsif grant.suspended?
            Refusal.new(:sign_in_required)
          end
        in { withdraw: reason }
          grant.transition!('withdrawn', reason, now:)
          Refusal.new(:no_push_access)
        in { suspend: 'app_not_installed' }
          suspend_app(grant, now)
        in { refuse: code }
          Refusal.new(code)
        end
      end

      private

        def refusal_for_state(grant)
          if grant.ended?
            Refusal.new(:grant_ended)
          elsif grant.pending?
            Refusal.new(:invalid_code, 'This grant is not enrolled')
          end
        end

        def app_suspended?(grant) = grant.suspended? && grant.state_reason == 'app_not_installed'

        def push_check(grant, identity, token, retried: false)
          generation = identity.token_generation
          repository = GithubApp.user_repository(token, grant.repository_id)
          repository[:push] ? { ok: true } : { withdraw: 'no_push_access' }
        rescue GithubApp::Unauthorized
          identity.reload
          # Another request refreshed the pair since this token was read, and stored the new one.
          if !retried && identity.token_generation != generation
            return push_check(grant, identity, identity.access_token, retried: true)
          end

          { suspend_user: identity.token_generation, refuse: :sign_in_required }
        rescue GithubApp::NotFound
          coverage_outcome(grant)
        rescue GithubApp::IpAllowList
          { refuse: :ip_allow_list }
        rescue GithubApp::Error
          { keep: true }
        end

        def coverage_outcome(grant)
          case GithubApp.coverage(grant.installation_id, grant.repository_id)
          when :covered then { withdraw: 'no_push_access' }
          else { suspend: 'app_not_installed' }
          end
        rescue GithubApp::IpAllowList
          { refuse: :ip_allow_list }
        rescue GithubApp::Error
          { keep: true }
        end

        # Mints, stores the token before returning it (eng D21), and deletes the grant's expired
        # tokens. Returns Minted, or the Refusal to report.
        def issue(grant, now:)
          token = installation_token(grant, now:)
          return token if token.is_a?(Refusal)

          grant.issued_tokens.create!(token: token.token, expires_at: token.expires_at)
          IssuedToken.purge_expired_for!(grant, now)
          Minted.new(token: token.token, expires_at: token.expires_at)
        end

        # A 404 or repository-access 422 for the stored installation re-resolves the installation
        # once (it changes on reinstall); the token is still scoped by repository ID.
        def installation_token(grant, now:, retried: false)
          GithubApp.installation_token(grant.installation_id, grant.repository_id)
        rescue GithubApp::NotFound, GithubApp::NotCovered
          return suspend_app(grant, now) if retried

          installation_id = re_resolve_installation(grant)
          return installation_id if installation_id.is_a?(Refusal)
          return suspend_app(grant, now) if [nil, grant.installation_id].include?(installation_id)

          grant.update!(installation_id:)
          installation_token(grant, now:, retried: true)
        rescue GithubApp::IpAllowList
          Refusal.new(:ip_allow_list)
        rescue GithubApp::Error
          Refusal.new(:github_unavailable)
        end

        # Called from inside `installation_token`'s rescue, where that method's other rescues do not
        # apply, so it maps GitHub's failures to refusals itself.
        def re_resolve_installation(grant)
          GithubApp.installation_id_for(grant.repository_full_name)
        rescue GithubApp::NotFound
          nil
        rescue GithubApp::IpAllowList
          Refusal.new(:ip_allow_list)
        rescue GithubApp::Error
          Refusal.new(:github_unavailable)
        end

        def suspend_app(grant, now)
          grant.transition!('suspended', 'app_not_installed', now:) if !app_suspended?(grant)
          Refusal.app_not_installed(grant.repository_full_name)
        end

        # Cancels expired pending grants and deletes old audit rows (no scheduler, eng D16). Runs
        # after the mint releases its grant's lock, since it takes other grants' locks, and never
        # fails a mint whose token is already stored.
        def housekeeping!(now)
          WorkroomGrant.pending.where(enrolment_code_expires_at: ...now).find_each do |pending|
            pending.with_lock do
              pending.transition!('cancelled', 'code_expired', now:) if pending.pending?
            end
          end
          BrokerEvent.purge_old!(now)
        rescue StandardError => e
          Rails.logger.warn("[broker] housekeeping failed: #{e.class}")
        end

        def enqueue_user_suspension(user_id, generation)
          SuspendUserGrantsJob.perform_later(user_id, generation)
        rescue StandardError => e
          Rails.logger.warn("[broker] suspension enqueue failed for user=#{user_id}: #{e.class}")
        end
    end
  end
end
