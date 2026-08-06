# frozen_string_literal: true

class HomeController < ApplicationController
  include ControllerConcerns::CardTabs

  allow_unauthenticated_access only: :landing_page

  def landing_page
    @layout = Views::Layouts::Base
  end

  def show
    load_card_tabs
  end
end
