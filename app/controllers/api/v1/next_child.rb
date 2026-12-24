# frozen_string_literal: true

# Working through a parent's children: find the first one that can be taken (Card::NextChild), and
# claim it. Finding is a read, sent as a POST because the request is too structured for a query.
module Api::V1::NextChild
  def next_child
    body = request_body('FindNextChild')
    return if performed?

    parent = Card.visible_to(Current.user).find(params[:id])
    found = Card::NextChild.new(parent, actor: Current.user, eligible: eligible(parent, body))
    render json: { dataset_id: dataset.id, data: found.card && card_detail(found.card),
                   skipped: skipped_details(found),
                   workflows_not_given: found.workflows_not_given.map { it.slice(:id, :name) } }
  rescue ApplicationCommand::Refused => e
    render_error(:unprocessable_content, e.reason, I18n.t(e.reason, scope: 'commands.refused'))
  end

  def claim_next_child
    mutate('ClaimNextChild') do |parent, body|
      result = Card::ClaimNextChild.call(card: parent, actor: Current.user,
                                         child_id: body.fetch('child_id'),
                                         eligible: eligible(parent, body))
      child = check_command!(result)
      mutation_result(card_detail(child), warnings: result.warnings)
    end
  end

  private

    # A status that isn't the workflow's would match no card, which would read as "nothing to do",
    # so a wrong id is not found instead.
    def eligible(parent, body)
      entries = body.fetch('eligible')
      if entries.uniq { it['workflow_id'] }.size < entries.size
        raise ApplicationCommand::Refused.new(:workflow_repeated, {})
      end

      statuses = Status.where(workflow: parent.organisation.workflows).pluck(:id, :workflow_id).to_h
      entries.map do |entry|
        workflow_id, status_ids, start = entry.values_at('workflow_id', 'status_ids',
                                                         'start_status_id')
        named = [*status_ids, *start]
        raise ActiveRecord::RecordNotFound if named.any? { statuses[it] != workflow_id }

        { workflow_id:, status_ids:, start_status_id: start }
      end
    end

    def skipped_details(found)
      found.skipped.map do |reason, count|
        { reason:, count:, message: I18n.t(reason, scope: 'commands.next_child', count:) }
      end
    end
end
