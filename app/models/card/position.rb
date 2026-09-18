# frozen_string_literal: true

class Card
  # Where a card sits in the workflow: a pipeline plus a lane, or triage. See CONTEXT.md for the
  # word, and WORKFLOW.md for how the workflow behaves.
  #
  # A Position is always whole. There is no pipeline without a lane, and no lane without a pipeline
  # — except `triage`, which is the one lane defined by having no pipeline, in both directions.
  # That rule is the constructor's job rather than a validation's, so holding a Position tells you
  # where a card is without having to inspect it first:
  #
  #   Card::Position.new(pipeline: dev, lane: 'doing')   # => dev · doing
  #   Card::Position.triage                              # => triage
  #   Card::Position.new(pipeline: nil, lane: 'doing')   # => raises Incoherent
  #   Card::Position.new(pipeline: dev, lane: 'triage')  # => raises Incoherent
  #
  # It deliberately knows nothing about which moves are legal. The graph lives on Card
  # (`LANE_GRAPH`) and is enforced on write by `ModelConcerns::Stateful`; a Position is a place,
  # not a move. It also cannot express a partial position — "this pipeline, any lane" is a
  # different question, asked through Pipeline. See docs/adr/0001-position-is-always-whole.md.
  #
  # Data rather than a plain class for the value semantics: two Positions naming the same pipeline
  # and lane are equal and hash alike, which is what lets callers compare them instead of comparing
  # two loose locals in the right order.
  Position = Data.define(:pipeline, :lane)

  # Reopened rather than written as a `Data.define` block, because a constant assigned inside that
  # block resolves lexically to Card and lands at `Card::Incoherent`.
  class Position
    # Raised rather than collected as a validation error: an incoherent pair is a bug at the call
    # site, not something a person typed. The user-facing path keeps its own validation, which asks
    # this class the same question and adds a locale key — see Card#lane_and_pipeline_agree.
    class Incoherent < ArgumentError; end

    # The lane a card is in when it is in no pipeline, and the only such lane.
    TRIAGE = 'triage'

    class << self
      def triage = new(pipeline: nil, lane: TRIAGE)

      # How a position reads: "dev · doing", or bare "triage" when there is no pipeline.
      #
      # Takes a NAME rather than a pipeline, so the one definition of the format serves both
      # callers. A card page holds the record; a list holds only the name, because
      # `Card.with_current_position` selects it as an alias to avoid a query per row. Building a
      # Position per row to render one would put that query back.
      def label(pipeline_name:, lane:) = pipeline_name ? "#{pipeline_name} · #{lane}" : lane.to_s

      # True when this pairing is one a card can actually be in. Both directions: triage takes no
      # pipeline, and every other lane requires one.
      #
      # Takes an id rather than a record, because the validation that asks it runs against queued
      # attributes where no pipeline has been loaded.
      def coherent?(pipeline_id:, lane:) = (lane.to_s == TRIAGE) == pipeline_id.nil?
    end

    def initialize(pipeline:, lane:)
      lane = lane.to_s
      if !Position.coherent?(pipeline_id: pipeline&.id, lane:)
        held = pipeline ? pipeline.name : 'no pipeline'
        raise Incoherent, "#{lane} cannot be paired with #{held}"
      end

      super
    end

    def triage? = lane == TRIAGE
    def pipeline_id = pipeline&.id
    def to_s = Position.label(pipeline_name: pipeline&.name, lane:)
  end
end
