# frozen_string_literal: true

class PagesController < ApplicationController
  allow_unauthenticated_access

  before_action { @layout = Views::Layouts::Base }

  meta_tag :description,
           Views::Pages::Workroom::PAGE_DESCRIPTION,
           only: :workroom

  # GitHub's login rule: letters, digits and single hyphens, at most 39 characters.
  GITHUB_OWNER = /\A[A-Za-z0-9](?:[A-Za-z0-9]|-(?=[A-Za-z0-9])){0,38}\z/

  # The public page an org admin is sent to when the Workroom GitHub App is not installed
  # (CEO E4, design D8, D14, D16). Static: no GitHub call, no status. The owner appears in the
  # heading, so anything that is not a GitHub login is a 404 rather than a lookalike page (eng E4).
  def install
    raise ActionController::RoutingError, 'Not Found' if !GITHUB_OWNER.match?(params[:owner].to_s)

    render Views::Pages::Install.new(owner: params[:owner],
                                     install_url: GithubApp.install_url)
  end
end
