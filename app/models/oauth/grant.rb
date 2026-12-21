# frozen_string_literal: true

# Doorkeeper's resource_owner_id points at a single consent, not a disposable dataset user.
# Revoking it retires the whole refresh family without affecting another installation.
class Oauth::Grant < ApplicationRecord
  self.table_name = 'oauth_grants'

  belongs_to :application, class_name: 'Doorkeeper::Application'
  # A client can register several callbacks. Show the one used for this particular connection.
  has_one :authorization_code, class_name: 'Doorkeeper::AccessGrant',
                               foreign_key: :resource_owner_id, inverse_of: false,
                               dependent: :restrict_with_exception
  delegate :name, to: :application, prefix: :client

  scope :active, -> { where(revoked_at: nil) }

  def self.for_user(user)
    active.where(email_address: user.email_address).order(created_at: :desc)
  end

  def self.revoke!(user, id) = for_user(user).find(id).tap(&:revoke!)

  def self.retire_except!(emails)
    active.where.not(email_address: emails).find_each(&:revoke!)
  end

  def revoke! = update!(revoked_at: Time.current)
  def scopes = permissions.split

  def self.for_credential(credential, resource)
    grant = active.find_by(id: credential.resource_owner_id,
                           application_id: credential.application_id, resource:)
    grant if grant && PrivateAccess.allows?(grant.email_address)
  end

  Access = Data.define(:user, :scopes)

  def self.authenticate(request, path)
    raw = request.authorization.to_s[%r{\ABearer +([a-z0-9._~+/-]+=*)\z}i, 1]
    return if !raw

    token = Doorkeeper::AccessToken.by_token(raw)
    return if !token&.accessible?

    grant = for_credential(token, Oauth.issuer(request) + path)
    return if !grant

    user = User.find_by(email_address: grant.email_address)
    Access.new(user, token.scopes.to_a) if user
  end
end
