# frozen_string_literal: true

module Views
  class Cards::Edit < Application
    controller_variable resource: :card

    def view_template
      main do
        h1 { 'Edit card' }

        render Components::Card::Resource::Form.new(@card)
      end
    end
  end
end
