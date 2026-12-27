# frozen_string_literal: true

class ProjectsController < ApplicationController
  include ControllerConcerns::Crud
  include ControllerConcerns::CardTabs
  include ControllerConcerns::SyncFragment

  syncs :overview, :show

  # Crud's own list, plus the Overview. Redeclaring a callback replaces it, so the list is whole.
  before_action :set_resource, only: %i[new create show edit update destroy overview] # rubocop:disable Rails/LexicallyScopedActionFilter

  # Every open card of the project in five columns, one per category, whatever workflow each is on
  # (ADR 0004). Within a column, cards follow their workflows' board order, then each status's one
  # card order. Read-only: moving a card is a board's job, where the statuses are.
  def overview
    @card_filters = card_filters
    cards = filtered(@project.cards.where(closed_at: nil))
            .with_current_status.with_number.includes(:assignee, :parent)
            .reorder('statuses.position', :board_position, created_at: :desc).to_a
    Card.count_open_blockers(cards)
    @overview = Status.categories.keys.index_with { [] }
    cards.each { (@overview[it.status_category] ||= []) << it }
    @workflows = @project.workflows.active.order(:name).to_a
    names = Workflow.where(id: Status.where(id: cards.map(&:current_state)).select(:workflow_id))
                    .pluck(:id, :name).to_h
    @workflow_names = Status.where(id: cards.map(&:current_state)).pluck(:id, :workflow_id)
                            .to_h.transform_values { names[it] }
  end

  def show
    load_card_tabs(organisation:, project: @project, default: 'open')
    super
  end

  # The code a new project with this name would be given, for its form to offer.
  def suggested_code
    render plain: ProjectCode.suggest(params[:name].to_s, organisation:)
  end

  # Deleting a project detaches its cards, which is Projects::Destroy's to do (ADR 0005). Anyone
  # who can reach it here — any member of its organisation — may.
  def destroy
    result = Projects::Destroy.call(project: @project, actor: Current.user)
    refused_to = edit_organisation_project_path(organisation, @project)
    redirect_after_command(result, to: organisation, refused_to:) do
      t('flash.projects.destroy.notice')
    end
  end

  private

    def set_resource = @project = super

    # The Overview renders the project's cards and its name: the organisation's board stream
    # carries every card write, and the project's stream its renames and workflow changes. Named
    # from the URL, before any data is read (ControllerConcerns::SyncFragment).
    #
    # Every board the viewer belongs to, not only this project's. All BoardChannel pages share one
    # leader tab, and this page may be the leader an open dashboard follows. Joining an
    # organisation signals only the viewer's personal board, so without it this page would never
    # refetch, never see its head keys change, and never resubscribe to the new organisation.
    def sync_stream_names
      return [] if Current.user.organisation_ids.exclude?(params[:organisation_id])

      Sync::Streams.for_user(Current.user) + [Sync::Streams.for_project(params[:id])]
    end

    def collection = organisation.projects.order(:name)

    def location_after_save = [organisation, @resource]
    def collection_route = [organisation]

    def organisation
      @organisation ||= Current.user.organisations.find(params[:organisation_id])
    end

    def creatable_params = params.expect project: %i[name code]
    def updatable_params = params.expect project: %i[name code]
end
