# frozen_string_literal: true

# A card's position is a pipeline plus a lane, and the pipeline is a row whose id a test does not
# want to look up by hand every time. These resolve it by name against whichever set the card can
# actually reach — its project's, or the system set when it has no project.
module CardPositionTestHelper
  # The pipeline a card of this project would enter, by name.
  def pipeline_for(card, name)
    Pipeline.active.for_project(card.project_id).find_by!(name:)
  end

  # Move a card to a named pipeline and lane. Returns the card.
  def move_card(card, pipeline_name, lane)
    card.update!(pipeline_id: pipeline_for(card, pipeline_name).id, state: lane)
    card
  end

  # The params a position change posts. The two halves always travel together — an incoherent
  # pair is a 422, by design.
  def position_params(card, pipeline_name, lane)
    { pipeline_id: pipeline_for(card, pipeline_name).id, state: lane }
  end
end
