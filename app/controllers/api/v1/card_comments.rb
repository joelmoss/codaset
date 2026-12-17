# frozen_string_literal: true

module Api::V1::CardComments
  def add_comment
    mutate('AddComment', scope: 'comments:write', status: :created) do |card, body|
      mutation_result(comment_detail(post_comment(card, body.fetch('body'))))
    end
  end

  def edit_comment
    mutate('EditComment', scope: 'comments:write') do |card, body|
      result = Card::EditComment.call(**comment_inputs(card, body), body: body.fetch('body'))
      comment = check_command!(result)
      mutation_result(comment_detail(comment))
    end
  end

  def delete_comment
    mutate('DeleteComment', scope: 'comments:write') do |card, body|
      comment = check_command!(Card::DeleteComment.call(**comment_inputs(card, body)))
      mutation_result(comment_detail(comment))
    end
  end

  private

    def comment_inputs(card, body)
      id = request.path_parameters.fetch(:comment_id)
      raise ActiveRecord::RecordNotFound if !Api::V1::CardFilters::UUID.match?(id)

      { card:, actor: Current.user, comment: card.comments.find(id),
        original_body: body.fetch('original_body') }
    end

    def post_comment(card, text)
      check_command!(Card::AddComment.call(card:, actor: Current.user, body: text))
    end
end
