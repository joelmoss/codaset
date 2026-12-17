# frozen_string_literal: true

class HomeController < ApplicationController
  include ControllerConcerns::CardTabs
  include ControllerConcerns::SyncFragment

  syncs :show

  def show
    load_card_tabs
    @cards = @cards.joins('LEFT JOIN workflows ON workflows.id = statuses.workflow_id')
                   .select('workflows.name AS workflow_name').preload(:source)
    @grouped = params[:group] == 'project'
    @imported_at = Dataset.current&.imported_at
  end

  private

    def with_dataset_access(&)
      if !PrivateAccess.current.enabled? || cookies.signed[:session_id].blank?
        return request_authentication
      end

      super
    end

    def sync_stream_names = Sync::Streams.for_user(Current.user)

    def request_authentication
      return super if !PrivateAccess.current
      return head :unauthorized if sync_fragment?

      @layout = Views::Layouts::Base
      render Views::Pages::LandingPage.new
    end
end
