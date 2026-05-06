# frozen_string_literal: true

class DemoController < ApplicationController
  allow_unauthenticated_access only: :show
  before_action { @layout = Views::Layouts::Base }

  def show; end
end
