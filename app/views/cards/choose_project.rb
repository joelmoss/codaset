# frozen_string_literal: true

module Views
  # Shown when the board cannot tell which project to open: no `?project_id=`, nothing remembered
  # this session, and more than one project to choose from. Asking beats guessing — landing on the
  # wrong project's board without noticing is worse than one extra click.
  class Cards::ChooseProject < Application
    controller_variable :projects, :card_filters

    def view_template
      main do
        h1 { 'Which board?' }

        # The end of the road for a brand-new account, so it has to offer a way off it. Nothing
        # redirects here any more — every user is created with their own organisation, so the
        # membership gate that used to send them somewhere never fires. See Organisation.
        if @projects.empty?
          p do
            <<~_
              You have no projects yet. A board shows one project's workflow, so there is nothing
              here to show.
            _
          end

          p do
            organisation = Current.user.personal_organisation
            a(href: view_context.new_organisation_project_path(organisation)) do
              'Create your first project'
            end
          end
          return
        end

        p { "A board shows one project's workflow. Pick one — it will be remembered." }

        ul do
          @projects.each do |project|
            li do
              a(href: view_context.cards_path(project_id: project.id, **@card_filters)) do
                project.name
              end
            end
          end
        end
      end
    end
  end
end
