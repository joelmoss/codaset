# frozen_string_literal: true

class PagesController < ApplicationController
  allow_unauthenticated_access

  before_action { @layout = Views::Layouts::Base }
end
