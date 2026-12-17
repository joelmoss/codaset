# frozen_string_literal: true

module Views
  class Organisations::Show < Application
    controller_variable resource: :organisation
    controller_variable :cards, :active_tab, :tab_counts

    def view_template
      return render_synced if controller.sync_fragment?

      main { render_synced }
    end

    private

      def render_synced
        render Components::Sync::Stream.new(subscription: { channel: 'Sync::BoardChannel' },
                                            heads: controller.sync_heads) do
          section do
            ul do
              @organisation.projects.order(:created_at).each do |project|
                li do
                  a(href: view_context.organisation_project_path(@organisation, project)) do
                    project.name
                  end
                end
              end
            end
          end

          section do
            render Components::Card::Tabs.new(@cards, active: @active_tab, counts: @tab_counts)
          end
        end
      end
  end
end
