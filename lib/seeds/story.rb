# frozen_string_literal: true

require 'active_support/testing/time_helpers'

module Seeds
  # Seeds a few cards by doing to them what people did, in order, through the app's own commands and
  # with the clock set to when each thing happened. So a card's history, comments, links and stamps
  # are what the app writes, and a story the rules would refuse fails the seeding.
  #
  #   Seeds::Story.tell(organisation, 'Launch the new pricing page') do |title|
  #     on 40.days, ada
  #     launch = card title, project: website, type: :feature
  #     on 38.days, grace
  #     comment launch, 'Prices are agreed.'
  #   end
  #
  # A story is known by the title of its main card. While the organisation has that card the story
  # is not told again, and it is told in one transaction, so it is there whole or not at all.
  class Story
    include ActiveSupport::Testing::TimeHelpers

    # Between one thing and the next that the same `on` covers.
    STEP = 6.minutes

    def self.tell(organisation, title, &)
      return if Card.exists?(organisation:, title:)

      Card.transaction { new.instance_exec(title, &) }
    end

    # Who does what follows, and how long ago they began.
    def on(duration, actor)
      @at = duration.ago
      @actor = actor
    end

    def card(title, project:, type:, description: nil, workflow: nil)
      act do
        Card.create!(title:, type:, description:, project:, organisation: project.organisation,
                     creator: @actor, starting_workflow_id: workflow&.id)
      end
    end

    def child(parent, title, type: parent.type, project: parent.project, description: nil)
      run(Card::CreateChild, parent, child: Card.new(title:, type:, project:, description:))
    end

    def move(card, label)
      run(Card::Move, card, to: status(card, label))
    end

    def relocate(card, project) = run(Card::Relocate, card, project:)
    def assign(card, assignee) = run(Card::Assign, card, assignee:)

    def close(card, outcome)
      run(Card::Close, card, outcome: card.workflow.outcomes.active.find_by!(name: outcome))
    end

    def reopen(card) = run(Card::Reopen, card)
    def comment(card, body) = run(Card::AddComment, card, body:)
    def edit_comment(comment, body) = run(Card::EditComment, comment.card, comment:, body:)
    def block(card, by:) = run(Card::AddBlocker, card, blocker: by)
    def relate(card, other) = run(Card::AddRelated, card, related: other)

    private

      def run(command, card, **)
        result = act { command.call(card:, actor: @actor, **) }
        raise "#{command} on #{card.title.inspect} failed: #{result.message}" if result.refused?

        result.value
      end

      # As the actor, whom a new card's first move is recorded against.
      def act(&)
        travel_to(@at) { Current.set(api_user: @actor, &) }.tap { @at += STEP }
      end

      def status(card, label)
        card.workflow.statuses.active.includes(:stage).find { it.label == label } ||
          raise(ArgumentError, "#{card.workflow.name} has no status #{label.inspect}")
      end
  end
end
