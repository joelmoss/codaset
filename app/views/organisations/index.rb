# frozen_string_literal: true

module Views
  # The viewer's organisations, each summed up as an organisation's page sums up its projects.
  # Always at least one: a personal organisation is created with its user.
  class Organisations::Index < Application
    controller_variable resource: :organisations

    def view_template
      main(class: :@page) do
        header(class: :@header) do
          h1 { 'Your organisations' }
          a(href: view_context.new_organisation_path,
            data: { variant_button: true, variant: 'quiet' }) { 'Create organisation' }
        end
        render Components::CardSummary.new(
          records: @organisations.to_a, cards: ::Card.visible_to(Current.user),
          by: :organisation_id, path: ->(org) { view_context.organisation_path(org) },
          note: ->(org) { view_context.pluralize(projects.fetch(org.id, 0), 'project') }
        )
      end
    end

    private

      # How many projects each has.
      def projects
        @projects ||= ::Project.where(organisation: @organisations.to_a)
                               .group(:organisation_id).count
      end
  end
end
