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

  normalizes :email_address, with: ->(e) { e.strip.downcase }
end
