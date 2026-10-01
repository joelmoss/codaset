# frozen_string_literal: true

# An installation token the broker handed to a remote workroom's agent. Stored (encrypted) so it
# can be revoked when its grant ends, rather than left to live out its hour (eng D10).
#
# Revocation is durable (eng X3, R30): ending a grant sets `revoke_requested_at` in the same
# transaction, and a job revokes each token after commit. If that job is lost, `sweep!` (run by
# every broker request) claims up to 20 due tokens and re-queues them, at most once per token
# every five minutes, and never calls GitHub itself. GitHub revokes a token only when called with
# that token, so a second attempt on a revoked or expired token answers 401, which counts as done.
class IssuedToken < ApplicationRecord
  SWEEP_BATCH = 20
  SWEEP_AFTER = 1.minute
  REQUEUE_AFTER = 5.minutes

  belongs_to :workroom_grant

  encrypts :token

  validates :token, :expires_at, presence: true

  scope :unexpired, ->(now = Time.current) { where('expires_at > ?', now) }
  scope :expired, ->(now = Time.current) { where(expires_at: ..now) }
  scope :unrevoked, -> { where(revoked_at: nil) }

  # Unexpired, not revoked and not already marked: what ending a grant must mark.
  def self.awaiting_revocation_candidates(now = Time.current)
    unexpired(now).unrevoked.where(revoke_requested_at: nil)
  end

  def self.enqueue_revocations_after_commit(ids)
    ActiveRecord.after_all_transactions_commit { enqueue_revocations(ids) }
  end

  # Claims due revocations whose job may have been lost, and re-queues them. Runs one UPDATE with
  # FOR UPDATE SKIP LOCKED, so concurrent sweeps claim different rows.
  def self.sweep!(now = Time.current)
    binds = { now:, due: now - SWEEP_AFTER, requeue: now - REQUEUE_AFTER, batch: SWEEP_BATCH }
    ids = connection.select_values(sanitize_sql_array([<<~SQL.squish, binds]))
      UPDATE issued_tokens SET revoke_enqueued_at = :now
      WHERE id IN (
        SELECT id FROM issued_tokens
        WHERE revoked_at IS NULL AND revoke_requested_at <= :due AND expires_at > :now
          AND (revoke_enqueued_at IS NULL OR revoke_enqueued_at <= :requeue)
        ORDER BY revoke_requested_at
        LIMIT :batch
        FOR UPDATE SKIP LOCKED
      )
      RETURNING id
    SQL
    enqueue_revocations(ids)
    ids
  end

  # Each queued job stamps `revoke_enqueued_at`, so a sweep leaves it alone for five minutes rather
  # than queueing a second job while the first is still waiting or retrying. Enqueue failures
  # (Redis down) are logged, not raised: the token stays marked and the next sweep re-queues it.
  def self.enqueue_revocations(ids)
    ids.each do |id|
      RevokeIssuedTokenJob.perform_later(id)
      # A plain UPDATE, as `sweep!` does: no validations, so the encrypted token is not decrypted.
      connection.exec_update(sanitize_sql_array(
                               ['UPDATE issued_tokens SET revoke_enqueued_at = ? WHERE id = ?',
                                Time.current, id]
                             ))
    rescue StandardError => e
      Rails.logger.warn("[broker] revocation enqueue failed for issued_token=#{id}: #{e.class}")
    end
  end

  # Deletes a grant's expired tokens: nothing is left to revoke on them.
  def self.purge_expired_for!(grant, now = Time.current)
    where(workroom_grant: grant).expired(now).delete_all
  end

  # Rollback (eng R28, R32): revokes every unexpired, unrevoked token directly, one GitHub call
  # each. Returns [revoked, failed]. The runbook runs it after reverting the deploy, from the
  # pre-revert commit, so no broker route is left to mint a new token meanwhile.
  def self.revoke_all!(now = Time.current)
    revoked = failed = 0
    unrevoked.unexpired(now).find_each do |token|
      token.revoke!(now:)
      revoked += 1
    rescue GithubApp::Error => e
      failed += 1
      Rails.logger.error("[broker] rollback revoke failed for issued_token=#{token.id}: #{e.class}")
    end
    [revoked, failed]
  end

  def revoked? = revoked_at.present?

  # Revokes this token at GitHub. 204 (revoked now) and 401 (already revoked or expired) both
  # record revoked_at; anything else raises, so the job retries.
  def revoke!(now: Time.current)
    return if revoked?

    GithubApp.revoke_installation_token(token) if expires_at > now
    update!(revoked_at: now)
  end
end
