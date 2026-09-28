# frozen_string_literal: true

# A Mac signed in to the Workroom broker. It is known only by the public half of a P-256 key that
# never leaves the Mac (a Secure Enclave key where the Mac has one); every request it makes is a
# proof signed with that key (see `Broker::Proof`).
#
# Removing a Mac has two scopes (design review D10): `sign_out` stops the Mac's own requests, and
# its remote workrooms keep their GitHub access; `cut_off` also cancels every grant the Mac created,
# which revokes their tokens. Rows are kept after removal, as the account page's record of what was
# cut off.
class Device < ApplicationRecord
  REMOVAL_SCOPES = %w[sign_out cut_off].freeze

  belongs_to :user
  has_many :workroom_grants, dependent: :restrict_with_error

  validates :name, :public_jwk, :jwk_thumbprint, presence: true
  validates :name, length: { maximum: 100 }
  validates :removed_scope, inclusion: { in: REMOVAL_SCOPES }, allow_nil: true

  scope :active, -> { where(removed_at: nil) }
  scope :removed, -> { where.not(removed_at: nil) }

  def removed? = removed_at.present?

  # Removes the Mac. Callers hold no grant locks; cutting off takes each grant's lock in ID order.
  def remove!(scope:, now: Time.current)
    raise ArgumentError, "unknown removal scope #{scope.inspect}" if REMOVAL_SCOPES.exclude?(scope)

    transaction do
      lock!
      return if removed?

      update!(removed_at: now, removed_scope: scope)
      cut_off_grants!(now) if scope == 'cut_off'
      BrokerEvent.record!('device.removed', user_id:, device_id: id, scope:)
    end
  end

  private

    def cut_off_grants!(now)
      workroom_grants.open.order(:id).each do |grant|
        grant.with_lock { grant.transition!('cancelled', 'device_removed', now:) }
      end
    end
end
