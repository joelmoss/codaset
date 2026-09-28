# frozen_string_literal: true

# Permission for one remote workroom to get GitHub tokens for one repository, on behalf of the user
# whose Mac created it.
#
#   pending --enrol--> live --cancel--> cancelled                 (tokens revoked)
#   pending --code expires--> cancelled(code_expired)
#   live --push: false, or push-check 404 with the App still covering--> withdrawn  (tokens revoked)
#   live --App gone / repo deselected--> suspended(app_not_installed) --reinstall + checks--> live
#   live --user token dead (401 / bad_refresh_token)--> suspended(sign_in) --sign-in + check--> live
#   cancelled and withdrawn are terminal: nothing mints for them again.
#
# State lives in a column rather than Codaset's Stateful concern because every change happens
# under this row's lock alongside the mint path, and the audit trail is `broker_events`.
#
# Leaving `live` for any other state marks the grant's unexpired tokens for revocation in the same
# transaction; a job revokes them after commit, and `IssuedToken.sweep!` re-queues any whose job
# was lost (eng R30).
#
# The repository is identified by ID, never by name, so a rename cannot point a grant at a new
# repository that took the old name (eng D9, X1).
class WorkroomGrant < ApplicationRecord
  STATES = %w[pending live suspended cancelled withdrawn].freeze
  OPEN_STATES = %w[pending live suspended].freeze
  ENROLMENT_CODE_TTL = 10.minutes

  belongs_to :user
  belongs_to :device
  has_many :issued_tokens, dependent: :destroy

  validates :workroom_id, :repository_id, :repository_full_name, :installation_id, presence: true
  validates :state, inclusion: { in: STATES }

  scope :open, -> { where(state: OPEN_STATES) }

  STATES.each do |name|
    scope name, -> { where(state: name) }
    define_method(:"#{name}?") { state == name }
  end

  def ended? = cancelled? || withdrawn?

  def self.digest(code) = OpenSSL::Digest::SHA256.hexdigest(code.to_s)

  # Creates a pending grant and returns it with its one-time enrolment code (128 bits), which is
  # stored only as a digest.
  def self.create_with_code!(**)
    code = SecureRandom.urlsafe_base64(16)
    grant = create!(**, enrolment_code_digest: digest(code),
                        enrolment_code_expires_at: ENROLMENT_CODE_TTL.from_now,
                        push_checked_at: Time.current)
    [grant, code]
  end

  def enrolment_code_expired?(now = Time.current)
    enrolment_code_expires_at.nil? || enrolment_code_expires_at <= now
  end

  # Moves the grant to `new_state` with `reason`. Callers hold the row lock (or call inside
  # `with_lock`). Any state but live marks unexpired tokens for revocation; ended grants never move.
  def transition!(new_state, reason = nil, now: Time.current)
    raise ArgumentError, "unknown state #{new_state.inspect}" if STATES.exclude?(new_state)
    return if ended?

    from = state
    update!(state: new_state, state_reason: reason, state_changed_at: now)
    request_token_revocation!(now) if new_state != 'live'
    BrokerEvent.record!("grant.#{new_state}", user_id:, device_id:, workroom_grant_id: id,
                                              from:, reason:)
  end

  private

    def request_token_revocation!(now)
      tokens = issued_tokens.awaiting_revocation_candidates(now).to_a
      return if tokens.empty?

      tokens.each { it.update!(revoke_requested_at: now) }
      IssuedToken.enqueue_revocations_after_commit(tokens.map(&:id))
    end
end
