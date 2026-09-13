# frozen_string_literal: true

module ControllerConcerns::Crud
  extend ActiveSupport::Concern

  included do
    before_action :add_collection_breadcrumb
    before_action :set_resource, only: %i[new create show edit update destroy]
  end

  def index
    respond_with collection
  end

  def show
    respond_with @resource
  end

  def new
    add_breadcrumb 'Create'
    respond_with @resource
  end

  def create
    add_breadcrumb 'Create'
    params[:validate_only] ? validate_resource_on_create : save_resource_on_create
    respond_with @resource, location: _location_after_save, flash: !params[:validate_only]
  end

  def edit
    add_breadcrumb 'Edit'
    respond_with @resource
  end

  def update
    add_breadcrumb 'Edit'
    params[:validate_only] ? validate_resource_on_update : save_resource_on_update
    respond_with @resource, location: _location_after_save, flash: !params[:validate_only]
  end

  def destroy
    @resource.destroy
    respond_with @resource, location: collection_route
  end

  private

    def add_collection_breadcrumb
      add_breadcrumb :collection_display_name, :collection_route
    end

    def set_resource
      @resource = case action_name
                  when 'new' then resource_for_new
                  when 'create' then resource_for_create
                  when 'edit' then resource_for_edit
                  when 'update' then resource_for_update
                  else
                    collection.find(params[:id])
                  end
    end

    def resource_for_new = collection.new
    def resource_for_edit = collection.find(params[:id])
    def resource_for_create = collection.build(creatable_params)
    def resource_for_update = resource_for_edit.tap { it.assign_attributes updatable_params }

    def save_resource_on_create(...) = save_resource
    def save_resource_on_update(...) = save_resource(...)

    # A stateful model validates the transition before saving but *records* it in `after_save`,
    # under a row lock that re-reads the current state. Between those two moments another request
    # can move the record somewhere the queued transition is no longer legal from — into the
    # terminal state, or onto a different type whose graph does not contain it. The save then
    # raises out of the callback and the transaction rolls back, which is right; answering 500 is
    # not, because nothing is broken. Somebody simply got there first.
    #
    # Turning it into an ordinary validation failure means every caller already handles it: the
    # HTML path re-renders the form with the message, and the sync path gets the 422 it reverts on.
    # Fixing the race itself would mean taking the lock before validation, which is a change to
    # Stateful's contract for every host model, to buy nothing a retry does not.
    def save_resource(...)
      @resource.save(...)
    rescue ModelConcerns::Stateful::InvalidTransition
      @resource.errors.add(:state, :moved_by_someone_else)
      false
    end

    def validate_resource_on_create(...) = @resource.validate(...)
    def validate_resource_on_update(...) = @resource.validate(...)

    def resource_name = collection.model_name.singular_route_key.to_sym
    def resource_display_name = collection.model_name.human
    def collection_name = collection.model_name.route_key.to_sym
    def collection_display_name = collection.model_name.human.pluralize

    # The route to the collection, e.g. [:system, :locations]
    def collection_route = collection_name

    # The location to redirect to after saving a resource, e.g. :locations
    def location_after_save = collection_route
    def _location_after_save = params[:validate_only] ? nil : location_after_save

    def collection = raise NotImplementedError, 'Controller must implement #collection'
    def creatable_params = raise NotImplementedError, 'Controller must implement #creatable_params'
    def updatable_params = raise NotImplementedError, 'Controller must implement #updatable_params'
end
