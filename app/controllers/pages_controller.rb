# frozen_string_literal: true

class PagesController < ApplicationController
  allow_unauthenticated_access

  before_action { @layout = Views::Layouts::Base }

  meta_tag :description,
           Views::Pages::Workroom::PAGE_DESCRIPTION,
           only: :workroom
end
