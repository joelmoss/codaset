# frozen_string_literal: true

module Views
  # Shown when the board cannot tell which project to open: no `?project_id=`, nothing remembered
  # this session, and more than one project to choose from. Asking beats guessing — landing on the
  # wrong project's board without noticing is worse than one extra click.
  class Cards::ChooseProject < Application
    controller_variable :projects

    def view_template
      main do
        h1 { 'Which board?' }

        if @projects.empty?
          p do
            plain <<~TEXT
              You have no projects yet. A board shows one project's workflow, so there is nothing
              here to show.
            TEXT
          end
          return
        end

        p { "A board shows one project's workflow. Pick one — it will be remembered." }

        ul do
          @projects.each do |project|
            li { a(href: cards_path(project_id: project.id)) { project.name } }
          end
        end
      end
    end
  end
end
