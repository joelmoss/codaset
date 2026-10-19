# frozen_string_literal: true

# Serves the Workroom docs (see WorkroomDocs): each page as HTML or, at its `.md` URL, Markdown; the
# search index; llms.txt; and the pages' images.
class WorkroomDocsController < ApplicationController
  allow_unauthenticated_access

  before_action { @layout = Views::Layouts::Docs }

  rescue_from WorkroomDocs::NotFound do
    head :not_found
  end

  rescue_from WorkroomDocs::Unavailable do |error|
    Rails.logger.error(error.message)
    head :service_unavailable
  end

  def show
    @site = WorkroomDocs.site
    @page = @site.page(params.fetch(:page, 'index'))
    meta_tag :description, @page.description

    respond_to do |format|
      format.html { render Views::WorkroomDocs::Home.new if @page.name == 'index' }
      format.md { render plain: @page.markdown, content_type: 'text/markdown' }
    end
  end

  def search
    render json: WorkroomDocs.site.search_index
  end

  def llms
    render plain: WorkroomDocs.site.llms_txt(request.base_url)
  end

  def image
    site = WorkroomDocs.site
    # Only a name from the folder's own list of images, never a path built from the request.
    name = site.image_names.find { it == params[:path] } || raise(WorkroomDocs::NotFound)
    send_file site.image(name), disposition: :inline
  end
end
