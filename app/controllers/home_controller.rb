# frozen_string_literal: true

class HomeController < ApplicationController
  include ControllerConcerns::CardTabs

  def show
    load_card_tabs
  end
end
