# frozen_string_literal: true

# Be sure to restart your server when you modify this file.

# Configure parameters to be partially matched (e.g. passw matches password) and filtered from the
# log file.
# Use this to limit dissemination of sensitive information.
# See the ActiveSupport::ParameterFilter documentation for supported notations and behaviors.
Rails.application.config.filter_parameters += %i[
  passw email secret token _key crypt salt certificate otp code ssn cvv cvc
  title description body comment original _baseline changes search result
  oauth state arguments payload
]
Rails.application.config.filter_parameters << /\A(?:q|ref|key)\z/i
Rails.application.config.filter_redirect = [/[?&](?:code|state)=/]

# Active Record can load before this initializer. Its SQL bind filter must also cover the
# complete card or discussion stored in a mutation receipt's result.
ActiveSupport.on_load(:active_record) do
  self.filter_attributes |= Rails.application.config.filter_parameters
end
