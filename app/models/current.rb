# frozen_string_literal: true

class Current < ActiveSupport::CurrentAttributes
  attribute :session, :api_user, :api_client

  def user = api_user || session&.user
end
