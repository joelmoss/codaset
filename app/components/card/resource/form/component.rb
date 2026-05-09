# frozen_string_literal: true

module Components
  class Card::Resource::Form::Component < Application
    include Phlex::Rails::Helpers::FormWith

    prop :card, ::Card, :positional

    def view_template
      form_with model: @card do |form|
        if @card.errors.any?
          ul do
            @card.errors.full_messages.each { |msg| li { msg } }
          end
        end

        form.label :title
        form.text_field :title, required: true, autofocus: true

        form.label :description
        form.text_area :description

        form.label :organisation
        form.collection_select :organisation, Organisation.all, :id, :name

        form.label :assignee
        form.collection_select :assignee_id, User.order(:email_address), :id, :email_address,
                               include_blank: 'Unassigned'

        if (states = state_options)
          form.label :state
          form.select :state, states
        end

        hr

        form.submit
      end
    end

    private

      # Returns the list of states the card can currently transition to (plus its own current
      # state), or nil when no state field should be rendered. Hidden for unsaved records and for
      # cards in a terminal state, where the graph permits no further transitions.
      def state_options
        return nil if @card.new_record?

        case ::Card.state_graph.fetch(@card.current_state, [])
        in :any         then ::Card.state_graph.keys
        in []           then nil
        in [*permitted] then (permitted + [@card.current_state]).uniq
        end
      end
  end
end
