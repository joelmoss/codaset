# frozen_string_literal: true

class CardsController < ApplicationController
  include ControllerConcerns::Crud

  private

    def collection = Card.all

    def creatable_params = params.expect card: %i[title description]
    def updatable_params = params.expect card: %i[title description]
end
