# frozen_string_literal: true

module Views
  # Shown when the board cannot tell which project to open: no `?project_id=`, nothing remembered
  # this session, and more than one project to choose from. Asking beats guessing — landing on the
  # wrong project's board without noticing is worse than one extra click.
  #
  # It names projects and nothing about their cards: this page is not live, so a count would go
  # stale on it.
  class Cards::ChooseProject < Application
    controller_variable :projects, :card_filters

    def view_template
      main(class: :@page) do
        h1 { 'Which board?' }
        next render_none if @projects.empty?

        p { "A board shows one project's workflow. Pick one, and it will be remembered." }
        organisations.each { render_organisation(it) }
      end
    end

    private

      # The end of the road for a brand-new account, so it has to offer a way off it. Nothing
      # redirects here any more — every user is created with their own organisation, so the
      # membership gate that used to send them somewhere never fires. See Organisation.
      def render_none
        p do
          "You have no projects yet. A board shows one project's workflow, so there is nothing " \
            'here to show.'
        end
        a(href: view_context.new_organisation_project_path(Current.user.personal_organisation),
          data: { variant_button: true }) { 'Create your first project' }
      end

      def render_organisation(organisation)
        section(aria: { labelledby: "projects-#{organisation.id}" }) do
          h2(id: "projects-#{organisation.id}") { organisation.name }
          ul(role: 'list') do
            by_organisation.fetch(organisation.id).each do |project|
              li do
                a(href: view_context.cards_path(project_id: project.id, **@card_filters)) do
                  span { project.name }
                  whitespace
                  small { project.code }
                end
              end
            end
          end
        end
      end

      def by_organisation = @by_organisation ||= @projects.group_by(&:organisation_id)

      def organisations = ::Organisation.where(id: by_organisation.keys).order(:name)
  end
end
