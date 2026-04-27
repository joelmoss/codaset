# frozen_string_literal: true

module Views
  class Layouts::Application < Layouts::Base
    def body(&)
      super do
        yield

        render Components::Flash::Component
      end
    end
  end
end
