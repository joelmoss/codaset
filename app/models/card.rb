# frozen_string_literal: true

class Card < ApplicationRecord
  self.inheritance_column = 'nuffin' # STI not used, and `type` is used for the field type.

  include ModelConcerns::Stateful

  strip_attributes collapse_spaces: true

  enum :type, { bug: 0, feature: 1, chore: 2 }, validate: true

  belongs_to :creator, class_name: 'User', inverse_of: :created_cards
  belongs_to :assignee, class_name: 'User', optional: true, inverse_of: :assigned_cards
  belongs_to :organisation, optional: true
  belongs_to :project, optional: true

  stateful initial: 'triage',
           graph: {
             'triage' => :any,
             'plan:todo' => :any,
             'plan:doing' => :any,
             'plan:done' => :any,
             'dev:todo' => :any,
             'dev:doing' => :any,
             'dev:done' => :any,
             'qa:todo' => :any,
             'qa:doing' => :any,
             'qa:done' => :any,
             'closed:duplicate' => [],
             'closed:unplanned' => [],
             'closed:complete' => []
           }

  validates :title, presence: true
  validate :organisation_id_authorised_for_current_user
  validate :project_matches_organisation

  def to_s = title

  private

    # Captures the signed-in user's id on transitions made through the attributes API so the audit
    # trail can answer "who moved this card?". Falls back to nil for jobs/console flows where no
    # session is active — the concern persists whatever this returns without inspecting it.
    def transition_metadata = { actor_id: Current.user&.id }

    # Cross-tenant guard: when a card is saved on behalf of a signed-in user, the chosen
    # organisation must be one they belong to. Skipped for jobs/console/seeds where no session
    # is active (Current.user is nil), since those flows trust the caller. Read-side scoping
    # (CardsController#collection) is the matching half of this guard.
    def organisation_id_authorised_for_current_user
      return if organisation_id.blank?
      return if Current.user.nil?
      return if Current.user.organisation_ids.include?(organisation_id)

      errors.add(:organisation_id, :unauthorised)
    end

    # A project is always scoped to a single organisation, so a card that points at a project must
    # also point at that project's organisation. We enforce both halves: pick a project without an
    # org, or pick a project from a different org, and the card refuses to save.
    def project_matches_organisation
      return if project.blank?

      if organisation_id.blank?
        errors.add(:project, 'requires an organisation to be selected')
      elsif project.organisation_id != organisation_id
        errors.add(:project, 'must belong to the selected organisation')
      end
    end
end
