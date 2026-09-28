# frozen_string_literal: true

class User < ApplicationRecord
  strip_attributes collapse_spaces: true

  has_many :sessions, dependent: :destroy
  has_many :created_organisations, class_name: 'Organisation',
                                   foreign_key: :creator_id,
                                   inverse_of: :creator,
                                   dependent: :restrict_with_error
  has_many :created_cards, class_name: 'Card',
                           foreign_key: :creator_id,
                           inverse_of: :creator,
                           dependent: :restrict_with_error
  has_many :assigned_cards, class_name: 'Card',
                            foreign_key: :assignee_id,
                            inverse_of: :assignee,
                            dependent: :nullify
  has_many :organisation_memberships, dependent: :destroy
  has_many :organisations, through: :organisation_memberships

  # The Workroom credential broker: this user's GitHub account, the Macs they signed in from, and
  # the grants those Macs created for remote workrooms.
  has_one :github_identity, dependent: :destroy
  has_many :workroom_grants, dependent: :destroy
  has_many :devices, dependent: :destroy

  # Every user owns exactly one, enforced by a partial unique index on `creator_id`. It is the
  # tenant a card belongs to when nobody chose one, which is why there is no such thing as a card
  # without an organisation — see Organisation for why it cannot be renamed or deleted.
  has_one :personal_organisation, -> { where(personal: true) },
          class_name: 'Organisation', foreign_key: :creator_id, inverse_of: false,
          dependent: :restrict_with_error

  normalizes :email_address, with: ->(e) { e.strip.downcase }

  # On create rather than on demand: a user with no personal organisation is a user who cannot
  # hold a card, and every surface that reads it would need a fallback for a state that should
  # never exist. Fixtures bypass callbacks, so test/fixtures/organisations.yml carries its own.
  after_create :create_personal_organisation!

  private

    def create_personal_organisation!
      organisation = Organisation.create!(name: Organisation::PERSONAL_NAME, creator: self,
                                          personal: true)
      organisation.organisation_memberships.create!(user: self)
    end
end
