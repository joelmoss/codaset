# frozen_string_literal: true

require 'test_helper'
require_relative 'store_contract'

class Sync::StoreMemoryTest < ActiveSupport::TestCase
  include Sync::StoreContract

  def build_store = Sync::Store::Memory.new
end
