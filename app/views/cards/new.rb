# frozen_string_literal: true

module Views
  class Cards::New < Application
    controller_variable resource: :card

    def view_template
      main { render Components::Card::Composer.new(@card) }
    end
  end
end
