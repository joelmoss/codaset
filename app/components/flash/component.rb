# frozen_string_literal: true

module Components
  class Flash::Component < Application
    register_element :codaset_flash

    def view_template
      codaset_flash data: { flash: view_context.flash.to_hash }
    end
  end
end
