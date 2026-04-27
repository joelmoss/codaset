# frozen_string_literal: true

class DemoController < ApplicationController
  allow_unauthenticated_access only: :show

  def show; end
end
