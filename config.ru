# frozen_string_literal: true

# This file is used by Rack-based servers to start the application.

require_relative 'config/environment'

# Apply the allowlist before serving requests, never during migrations or dataset replacement.
PrivateAccess.current&.apply!

run Rails.application
Rails.application.load_server
