# frozen_string_literal: true

module Api::V1::CardActions
  # What to call the Undo of each change to a link, so a client knows which of them it was.
  LINK_UNDONE = { 'parent' => 'parent_undone', 'add_blocker' => 'blocker_undone',
                  'remove_blocker' => 'blocker_undone', 'add_related' => 'related_undone',
                  'remove_related' => 'related_undone' }.freeze

  def move
    mutate('MoveCard') do |card, body|
      verb = body.fetch('verb')
      status_id = destination(card, body)&.id
      result = Card::TakeAction.call(**action_inputs(card, body), verb:, status_id:)
      action_result(card, result)
    end
  end

  def relocate
    mutate('RelocateCard') do |card, body|
      project_id = body.fetch('project_id', card.project_id)
      project = card.organisation.projects.find(project_id) if project_id
      status = destination(card, body)
      result = Card::Relocate.call(**action_inputs(card, body), project:, status:)
      action_result(card, result)
    end
  end

  def close
    require_scope('comments:write') if request.request_parameters.key?('comment')
    return if performed?

    mutate('CloseCard') do |card, body|
      outcome = Outcome.where(workflow: card.organisation.workflows).find(body.fetch('outcome_id'))
      result = Card::Close.call(**action_inputs(card, body), outcome:)
      action_result(card, result) { post_comment(card, body['comment']) if body.key?('comment') }
    end
  end

  def reopen
    mutate('ReopenCard') do |card, body|
      result = Card::Reopen.call(**action_inputs(card, body))
      action_result(card, result)
    end
  end

  def undo
    mutate('UndoCardAction') do |card, body|
      fields = verifier.verified(body.fetch('undo_token'), purpose: undo_purpose(card))
      raise ApplicationCommand::Refused.new(:undo_unknown, {}) if !fields

      token = Card::UndoToken.from_params(fields)
      result = Card::Undo.call(card:, actor: Current.user, **token.to_h)
      action_result(card, result, undoing: token)
    end
  end

  private

    # JSON Schema accepts integral numbers such as 1.0 as integers.
    def action_inputs(card, body)
      { card:, actor: Current.user,
        expected_history_seq: Integer(body.fetch('expected_history_seq')) }
    end

    def destination(card, body)
      return if !body['status_id']

      Status.where(workflow: card.organisation.workflows).find(body['status_id'])
    end

    def action_result(card, result, undoing: nil)
      token = check_command!(result)
      yield if block_given?
      effects = []
      effects << { code: 'reopened', message: 'Reopened the card.' } if undoing&.reopen
      # Judged by the link alone, so the caller has not been shown any other change to the card.
      if undoing&.link
        code = LINK_UNDONE.fetch(undoing.action)
        effects << { code:, message: I18n.t(code, scope: 'commands.effects') }
      end
      if token&.reopen
        effects << { code: 'closed_on_arrival', message: "Closed as #{card.outcome.name}." }
      end
      if token && !undoing
        undo_token = verifier.generate(token.to_params, purpose: undo_purpose(card))
      end
      mutation_result(card_detail(card), warnings: result.warnings, effects:, undo_token:)
    end

    def verifier = Rails.application.message_verifier('api-v1-undo')

    def undo_purpose(card) = [dataset.id, Current.user.id, card.id].join(':')
end
