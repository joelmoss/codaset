# frozen_string_literal: true

class AddPipelineToTransitions < ActiveRecord::Migration[8.1]
  def change
    # A card's position is (pipeline, lane): this column plus `to_state`. NULL means the card is in
    # triage, which is the only lane that has no pipeline.
    #
    # `on_delete: :nullify` covers exactly one path — Project#destroy cascades to its pipelines, and
    # history rows reference them. No other flow destroys a pipeline (delete archives instead), so
    # no other flow blanks a name out of the timeline.
    add_reference :transitions, :pipeline, type: :uuid, null: true,
                                           foreign_key: { on_delete: :nullify }
  end
end
