# frozen_string_literal: true

class HomeController < ApplicationController
  def show
    redirect_to organisation_path(Current.user.organisations.order(:created_at).first)
  end
end
