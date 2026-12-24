# frozen_string_literal: true

class HomeController < ApplicationController
  include ControllerConcerns::CardTabs
  include ControllerConcerns::SyncFragment

  syncs :show

  def show
    # Rendering in an authentication callback skips the viewport and Proscenium's asset callbacks.
    if !Current.user
      @layout = Views::Layouts::Base
      return render Views::Pages::LandingPage.new
    end

    load_card_tabs
    @cards = @cards.joins('LEFT JOIN workflows ON workflows.id = statuses.workflow_id')
                   .select('workflows.name AS workflow_name').preload(:source)
    Card.count_open_blockers(@cards)
    @grouped = params[:group] == 'project'
    @imported_at = Dataset.current&.imported_at
  end

  private

    def with_dataset_access(&)
      # Session.resume needs no database in either case. Keep the public page up during resets.
      return yield if !PrivateAccess.current.enabled? || cookies.signed[:session_id].blank?

      super
    end

    def sync_stream_names
      Sync::Streams.for_user(Current.user) if Current.user
    end

    # A full request can show the landing page, but a dashboard fragment requires a session.
    def request_authentication
      head :unauthorized if sync_fragment?
    end
end
