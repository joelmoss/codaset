# frozen_string_literal: true

# The seed data's shared parts: see db/seeds.rb for its two sets.
module Seeds
  # The seed user a handle names, `<handle>@codaset.app`, made when missing. Both sets name people
  # this way, so an account in one is the same account in the other.
  def self.user(handle) = User.find_or_create_by!(email_address: "#{handle}@codaset.app")
end
