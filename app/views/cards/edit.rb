# frozen_string_literal: true

module Views
  class Cards::Edit < Application
    controller_variable resource: :card

    def view_template
      main do
        h1 { 'Edit card' }

        # Only here, not on `new`: an unsaved card has no id to lock against and nobody else can
        # be looking at it. The component renders the form bare in that case anyway.
        render Components::Sync::Locks.new(@card) do
          render Components::Card::Resource::Form.new(@card)
        end
      end
    end
  end
end
