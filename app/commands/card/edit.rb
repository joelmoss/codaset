# frozen_string_literal: true

# The card form's edit (ADR 0003): its title, type, description and assignee. Each is optional,
# and only the fields given are written, so a caller that names one field leaves the others as
# whoever last changed them left them — the form names only what its person changed
# (ControllerConcerns::FieldLevelWrites).
#
# The assignee is Card::Assign's write, in the same transaction, so a refused assignee leaves the
# rest unsaved too. It may be given as a user or an id; an id that is not there is refused as
# `not_a_member`, like any other assignee who cannot hold the card.
#
# A refusal leaves its reason on the card's errors too — a field the model rejected as itself, an
# assignee as `assignee` — so a form can show it beside the field.
class Card::Edit < Card::Command
  prop? :title, _Nilable(String)
  prop? :type, _Nilable(String)
  prop? :description, _Nilable(String)
  prop? :assignee, _Nilable(_Union(::User, String))
  prop :originals, _Nilable(Hash), default: nil

  def perform
    lock_in_order!(cards: [@card])
    if @originals
      fields.each_key do |field|
        refuse!(:conflict) if !(@originals.key?(field) && @card[field] == @originals[field])
      end
    end
    @card.assign_attributes(fields)
    refuse!(:invalid, message: @card.errors.full_messages.to_sentence) if !@card.save
    record_activity('edit') if fields.keys.any? { @card.saved_change_to_attribute?(it) }
    assign if given?(@assignee)
    @card
  end

  private

    def fields
      { title: @title, type: @type, description: @description }
        .select { |_field, value| given?(value) }
    end

    def given?(value) = !Literal::Undefined.equal?(value)

    def assign
      assignee = @assignee
      if assignee.is_a?(String) && assignee.present?
        assignee = ::User.find_by(id: assignee) ||
                   refuse_assignee!(:not_a_member, person: @assignee)
      end

      result = Card::Assign.call(card: @card, assignee: assignee.presence, actor: @actor)
      refuse_assignee!(result.reason, **result.interpolations) if result.refused?
    end

    def refuse_assignee!(reason, **interpolations)
      message = I18n.t(reason, scope: 'commands.refused', **interpolations)
      @card.errors.add(:assignee, reason, message:)
      refuse!(reason, **interpolations)
    end
end
