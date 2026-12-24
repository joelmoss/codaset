# frozen_string_literal: true

require 'json_schemer'

module Api::V1::Mutations
  extend ActiveSupport::Concern

  CONTRACT = JSONSchemer.openapi(YAML.safe_load_file(Rails.root.join('docs/openapi/v1.yml')))

  # The message counts every card, and the page lists them all.
  CONFIRMATION_CARDS = 50

  included do
    wrap_parameters false
  end

  private

    def mutate(operation, scope: 'cards:write', status: :ok)
      require_scope(scope)
      return if performed?

      body = request_body(operation)
      return if performed?

      key = request.headers['Idempotency-Key']
      if !key&.match?(/\A[!-~]{1,128}\z/)
        return render_error(:unprocessable_content, 'invalid_key',
                            'Supply an Idempotency-Key header.')
      end
      if RetiredApiKey.used?(Current.user, operation, key)
        return render_error(:conflict, 'stale_dataset',
                            'Key used before reset. Read the target and start a new operation.')
      end

      # Recheck visibility even for a replay. Never take a card lock before a command has had
      # the opportunity to lock its workflow, project and statuses.
      target = mutation_target(body)
      result = ApiMutation.run(actor: Current.user, dataset:, operation:, key:, body:,
                               target: request.path.downcase) do
        started = Time.current
        written = yield(target, body)
        dry_run = body.fetch('dry_run', false)
        written[:data] = without_new_number(written[:data], since: started) if dry_run
        written.merge(dataset_id: dataset.id, dry_run:)
      end
      render json: result, status:
    rescue ApiMutation::StaleDataset
      render_error(:conflict, 'stale_dataset', 'Read context and resolve the target again.')
    rescue ApiMutation::KeyConflict
      render_error(:conflict, 'key_conflict', 'Use a new key for a different request.')
    rescue ApplicationCommand::Refused => e
      if %i[not_visible linked_card_missing not_a_member comment_gone
            comment_not_on_card].include?(e.reason)
        return render_error(:not_found, 'not_found', 'Resource not found.')
      end

      return render_confirmation_needed(target, e) if e.reason == :confirmation_needed

      status = case e.reason
               when :not_comment_author then :forbidden
               when :conflict, :stale_history, :card_moved, :undo_stale,
                    :undo_link_changed, :undo_parent_gone, :parent_changed, :family_changed,
                    :child_gone, :next_child_changed, :anchor_moved, :not_blocked_by, :not_related,
                    :undo_linked_card_changed, :undo_linked_card_gone then :conflict
               else :unprocessable_content
               end
      render_error(status, e.reason,
                   I18n.t(e.reason, scope: 'commands.refused', **e.interpolations))
    rescue ActiveRecord::RecordInvalid => e
      render_error(:unprocessable_content, 'invalid', e.record.errors.full_messages.to_sentence)
    end

    # The JSON body, checked against the operation's schema and the data it was read from. Renders
    # the error when it won't do.
    def request_body(operation)
      body = canonical_ids(request.request_parameters)
      schema = CONTRACT.ref("#/components/schemas/#{operation}")
      if request.media_type != 'application/json' || !schema.valid?(body)
        render_error(:unprocessable_content, 'invalid_request',
                     "Expected a #{operation} JSON body.")
      # PostgreSQL cannot store NUL, so it would fail the same way on every retry.
      elsif nul?(body)
        render_error(:unprocessable_content, 'invalid_request',
                     'Text cannot contain NUL characters.')
      elsif body['dataset_id'] != dataset.id
        render_error(:conflict, 'stale_dataset', 'Read context and resolve the target again.')
      end
      body
    end

    # Nothing in a request can confirm: whoever holds the credential may be an agent. A person
    # finishes the action on the page linked here, signed in.
    def render_confirmation_needed(card, refusal)
      confirmation = refusal.interpolations.fetch(:confirmation)
      message = I18n.t(refusal.reason, scope: 'commands.refused', **refusal.interpolations)
      # Nothing was saved, and the page has no place for a comment, so it is not lost unnoticed.
      if request.request_parameters.key?('comment')
        message = "#{message} #{I18n.t('commands.refused.comment_not_saved')}"
      end
      cards = { open_blocker: confirmation.open_blockers, open_child: confirmation.open_children }
              .flat_map { |relation, list| list.map { [relation, it] } }
      cards = cards.first(CONFIRMATION_CARDS).map do |relation, listed|
        { id: listed.id, number: listed.number, title: listed.title.truncate(200),
          url: card_url(listed), relation: }
      end
      render json: { error: { code: refusal.reason, message:, retryable: false, cards:,
                              review_url: card_confirmation_url(card, confirmation.query) } },
             status: :unprocessable_content
    end

    # A preview is taken back, and the number it gave with it: the next card to need one takes it.
    # One the card already had is its own.
    def without_new_number(data, since:)
      return data if !data.key?(:number)

      given = CardNumber.find_by(card_id: data[:id], current: true)
      given && given.created_at >= since ? data.merge(number: nil) : data
    end

    # Commands return refusals; propagate them out of the enclosing receipt transaction so
    # even a multi-command operation can never commit a partial result.
    def check_command!(result)
      raise ApplicationCommand::Refused.new(result.reason, result.interpolations) if result.refused?

      result.value
    end

    def mutation_target(body)
      id = request.path_parameters[:card_id] || request.path_parameters[:id]
      return Current.user.organisations.find(body.fetch('organisation_id')) if !id

      raise ActiveRecord::RecordNotFound if !Api::V1::CardFilters::UUID.match?(id)

      Card.visible_to(Current.user).find(id)
    end

    # The schema accepts either case, while ids are stored and compared in lowercase. Only id
    # fields are folded, so text that happens to look like a UUID keeps its case.
    def canonical_ids(body)
      body.to_h { |field, value| [field, canonical_id(field, value)] }
    end

    def canonical_id(field, value)
      case value
      when Hash then canonical_ids(value)
      when Array then value.map { canonical_id(field, it) }
      when String
        id = field.end_with?('_id', '_ids') && Api::V1::CardFilters::UUID.match?(value)
        id ? value.downcase : value
      else value
      end
    end

    def mutation_result(data, warnings: [], effects: [], undo_token: nil)
      { data:, warnings: warning_details(warnings), effects:, undo_token: }
    end

    def warning_details(warnings)
      warnings.map do |code, args|
        { code:, message: I18n.t(code, scope: 'commands.warnings', **args) }
      end
    end
end
