# frozen_string_literal: true

class PagesController < ApplicationController
  allow_unauthenticated_access

  before_action { @layout = Views::Layouts::Base }

  meta_tag :description,
           'Workroom is a native macOS IDE with the terminal at its heart. Run agents, servers, ' \
           'tests and reviews across multiple projects and isolated Git or Jujutsu workrooms.',
           only: :workroom
end
