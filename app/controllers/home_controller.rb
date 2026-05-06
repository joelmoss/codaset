# frozen_string_literal: true

class HomeController < ApplicationController
  def show
    @cards = Card.all
  end
end
