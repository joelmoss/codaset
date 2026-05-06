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

        hr

        form.submit
      end
    end
  end
end
