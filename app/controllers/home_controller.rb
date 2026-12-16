# frozen_string_literal: true

class HomeController < ApplicationController
  include ControllerConcerns::CardTabs

  def show
    load_card_tabs
  end

  private

    def request_authentication
      return super if !private_access

      @layout = Views::Layouts::Base
      render Views::Pages::LandingPage.new
    end
end
