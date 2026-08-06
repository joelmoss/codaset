# frozen_string_literal: true

class HomeController < ApplicationController
  include ControllerConcerns::CardTabs

  def landing_page
    @layout = Views::Layouts::Base
  end

  def show
    load_card_tabs
  end
end
