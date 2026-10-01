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
  KINDS = {
    'dev' => 'Workroom Dev', 'nightly' => 'Workroom Nightly', 'release' => 'Workroom'
  }.freeze

  # The Workroom build that signed in, from the User-Agent its Mac sends with every request
  # (`BrokerClient.userAgent`): `Workroom/2.1.0 (nightly; build 4321)`. It is the client's own
  # claim, so it labels records; it never decides anything.
  Build = Data.define(:kind, :version, :number) do
    def to_s = "#{KINDS.fetch(kind)} #{version} (#{number})"
  end

  belongs_to :user
  has_many :workroom_grants, dependent: :restrict_with_error

  validates :name, :public_jwk, :jwk_thumbprint, presence: true
  validates :name, length: { maximum: 100 }
  validates :removed_scope, inclusion: { in: REMOVAL_SCOPES }, allow_nil: true

  scope :active, -> { where(removed_at: nil) }
  scope :removed, -> { where.not(removed_at: nil) }

  def removed? = removed_at.present?

  # A request's User-Agent as stored in `client`.
  def self.client_for(user_agent) = user_agent.to_s.first(255).presence

  def build
    match = client.to_s.match(%r{\AWorkroom/(\S+) \((dev|nightly|release); build (\S+)\)})
    match && Build.new(kind: match[2], version: match[1], number: match[3])
  end

  # The build for the account page, or the raw User-Agent from a build that predates it.
  def client_label = build&.to_s || client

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
