# frozen_string_literal: true

module Views
  class Projects::Show < Application
    controller_variable :organisation, :project

    def view_template
      main do
      end
    end
  end
end
