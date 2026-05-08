# frozen_string_literal: true

module ModelConcerns::Stateful
  extend ActiveSupport::Concern

  class InvalidTransition < StandardError; end

  class_methods do
    # Usage:
    #   stateful initial: "pending",
    #            graph: { "pending" => %w[confirmed cancelled], ... }
    def stateful(initial:, graph:)
      class_attribute :state_graph,   instance_writer: false, default: graph.freeze
      class_attribute :initial_state, instance_writer: false, default: initial

      has_many :transitions, -> { order(sort_key: :asc) }, # rubocop:disable Rails/InverseOf
               as: :stateable, dependent: :destroy
    end
  end

  def current_transition
    transitions.find_by(most_recent: true)
  end

  def current_state
    current_transition&.to_state || self.class.initial_state
  end

  def can_transition_to?(to_state)
    self.class.state_graph.fetch(current_state, []).include?(to_state)
  end

  def transition_to!(to_state, metadata: {})
    self.class.transaction do
      lock!

      from_state = current_state
      permitted  = self.class.state_graph.fetch(from_state, [])

      if permitted.exclude?(to_state)
        raise InvalidTransition,
              "Cannot transition #{self.class.name}##{id} from #{from_state} to #{to_state}"
      end

      transitions.where(most_recent: true).update_all(most_recent: nil) # rubocop:disable Rails/SkipsModelValidations

      transitions.create!(
        to_state: to_state,
        most_recent: true,
        sort_key: (transitions.maximum(:sort_key) || 0) + 1,
        metadata: metadata
      )
    end
  end

  def time_in_current_state
    Time.current - current_transition.created_at if current_transition
  end

  def entered_state_at(state)
    transitions.where(to_state: state).minimum(:created_at)
  end
end
