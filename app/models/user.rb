# frozen_string_literal: true

class User < ApplicationRecord
  has_many :sessions, dependent: :destroy
  has_many :created_organisations, class_name: 'Organisation',
                                   foreign_key: :creator_id,
                                   inverse_of: :creator,
                                   dependent: :restrict_with_error
  has_many :created_cards, class_name: 'Card',
                           foreign_key: :created_by_id,
                           inverse_of: :created_by,
                           dependent: :restrict_with_error
  has_many :organisation_memberships, dependent: :destroy
  has_many :organisations, through: :organisation_memberships

  normalizes :email_address, with: ->(e) { e.strip.downcase }
end
