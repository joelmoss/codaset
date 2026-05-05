# frozen_string_literal: true

module Views
  class Cards::New < Application
    controller_variable resource: :card

    def view_template
      main do
        h1 { 'Create a card' }

        render Components::Card::Resource::Form::Component.new(@card)
      end
    end
  end
end
