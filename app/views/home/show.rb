# frozen_string_literal: true

module Views
  # The dashboard: the viewer's cards from every organisation they belong to.
  class Home::Show < CardWorkspace
    private

      def page_path(query = {}) = view_context.root_path(query)
      def rail_label = 'Views'
      def render_place = h2 { 'Your cards' }
      def search_label = 'Search all cards'
      def filter_names = %i[organisation_id project_id blocked children]
  end
end
