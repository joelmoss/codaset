# frozen_string_literal: true

class PagesController < ApplicationController
  allow_unauthenticated_access

  before_action { @layout = Views::Layouts::Base }

  meta_tag :description,
           'Workroom is a native Mac development environment for parallel agentic work. Give ' \
           'every task an isolated Git worktree or Jujutsu workspace.',
           only: :workroom
end
