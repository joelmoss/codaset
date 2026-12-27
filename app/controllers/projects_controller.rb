# frozen_string_literal: true

class ProjectsController < ApplicationController
  include ControllerConcerns::Crud
  include ControllerConcerns::CardTabs
  include ControllerConcerns::SyncFragment
  include ControllerConcerns::SettingsSections

  syncs :show

  before_action :refuse_creating

  CREATING_ACTIONS = %w[new create suggested_code].freeze

  def show
    load_card_tabs(organisation:, project: @project, default: 'open')
    super
  end

  # The Overview is now the project page's By category layout. Old links keep their filters. An
  # action rather than a redirect in the routes, so private access hides it like any other page.
  def overview
    filters = request.query_parameters.slice('children', 'blocked')
    redirect_to organisation_project_path(params[:organisation_id], params[:id],
                                          **filters.symbolize_keys, layout: 'board'),
                status: :moved_permanently
  end

  # Its name and code, which only its admins may change.
  def update
    return super if @project.admin?(Current.user)

    redirect_to [organisation, @project], status: :see_other,
                                          alert: t('commands.refused.not_project_admin')
  end

  # The code a new project with this name would be given, for its form to offer.
  def suggested_code
    render plain: ProjectCode.suggest(params[:name].to_s, organisation:)
  end

  # Deleting a project detaches its cards, which is Projects::Destroy's to do (ADR 0005), as is
  # refusing anyone but an admin of it.
  def destroy
    result = Projects::Destroy.call(project: @project, actor: Current.user)
    redirect_after_command(result, to: organisation, refused_to: [organisation, @project]) do
      t('flash.projects.destroy.notice')
    end
  end

  private

    def set_resource = @project = super

    # Only an admin of the organisation may create a project in it, and nobody else is offered the
    # form. Named here rather than in `only:`, as they live in ControllerConcerns::Crud.
    def refuse_creating
      return if !action_name.in?(CREATING_ACTIONS) || organisation.admin?(Current.user)
      raise ActionController::RoutingError, 'Not Found' if action_name != 'create'

      redirect_to organisation, status: :see_other,
                                alert: t('commands.refused.create_project_needs_admin')
    end

    # All for its admins, but its workflows are for whoever manages them. Links to the settings are
    # offered on the same terms: every admin manages the workflows, so anyone who may not has none.
    # A personal organisation has nobody else to make an admin.
    def settings_sections
      if @project.admin?(Current.user)
        return %w[name workflows admins delete] - (organisation.personal? ? %w[admins] : [])
      end

      organisation.manages_workflows?(Current.user) ? %w[workflows] : []
    end

    # The page renders the project's cards and its name: the organisation's board stream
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
