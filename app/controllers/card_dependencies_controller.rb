# frozen_string_literal: true

# Which cards block which, from either card's page. `as` says how the other card relates to this
# one: `blocked_by` it, or this one `blocks` it. The link is the same either way, so both go through
# Card::AddBlocker and Card::RemoveBlocker with the blocked card first.
class CardDependenciesController < ApplicationController
  WAYS = %w[blocked_by blocks].freeze

  before_action :set_card
  before_action :set_way, only: %i[new create]

  def new
    @candidates = Card::Candidates.new(@card, viewer: Current.user, query: params[:q])
  end

  def create
    again = new_card_dependency_path(@card, as: @as, q: params[:q].presence)
    other = Card.visible_to(Current.user).find_by(id: params[:other_id])
    if other.nil?
      return redirect_to again, status: :see_other, alert: t('commands.refused.blocker_missing')
    end

    blocked, blocker = @as == 'blocks' ? [other, @card] : [@card, other]
    answer(Card::AddBlocker.call(card: blocked, actor: Current.user, blocker:), blocked,
           'dependency_added', other, refused_to: again)
  end

  def destroy
    link = CardDependency.where(blocker: @card).or(CardDependency.where(blocked: @card))
                         .includes(:blocker, :blocked).find_by(id: params[:id])
    if link.nil?
      return redirect_to card_path(@card), status: :see_other,
                                           alert: t('flash.cards.dependency_gone')
    end

    other = link.blocker == @card ? link.blocked : link.blocker
    result = Card::RemoveBlocker.call(card: link.blocked, actor: Current.user,
                                      blocker: link.blocker)
    answer(result, link.blocked, 'dependency_removed', other)
  end

  private

    # An Undo belongs to the blocked card, whichever page it is offered on.
    def answer(result, blocked, message, other, refused_to: card_path(@card))
      redirect_after_command(result, to: card_path(@card), refused_to:,
                                     undo_card: (blocked if blocked.id != @card.id)) do
        title = other.title.truncate(Card::Family::TITLE_IN_MESSAGE)
        t(message, scope: 'flash.cards', card: title)
      end
    end

    def set_way
      @as = params[:as]
      head :bad_request if WAYS.exclude?(@as)
    end

    # The header shows the card's organisation and project, as the card's own page does.
    def set_card
      @card = Card.visible_to(Current.user).find(params[:card_id])
      @organisation = @card.organisation
      @project = @card.project
    end
end
