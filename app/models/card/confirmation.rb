# frozen_string_literal: true

# What a person has to see and agree to before a command goes ahead: the children still open when
# their parent is closed, and the blockers still open when the card they block is started. A command
# that needs one is refused with it, and it says what to run to finish: `perform` is the command's
# endpoint (see CardConfirmationsController) and `params` what to post there.
#
# The digest covers exactly the cards shown. The page posts it back, so an answer given for one list
# is not taken for another. It is not a secret, and nothing but the page is told it: the API has no
# field for it, so an agent cannot answer for the person it works for.
Card::Confirmation = Data.define(:perform, :params, :open_children, :open_blockers) do
  def self.digest(*lists)
    Digest::SHA256.hexdigest(lists.map { |ids| ids.sort.join(',') }.join('|'))
  end

  # Starting is entering In progress from another category, or by being reopened there. Asked by the
  # commands, and by Card::Actions to say so beforehand.
  def self.starts?(card, destination, reopened: false)
    destination.in_progress? && (reopened || !card.status&.in_progress?)
  end

  def needed? = open_children.any? || open_blockers.any?
  def digest = self.class.digest(open_children.map(&:id), open_blockers.map(&:id))
  def query = { perform:, **params }.compact

  # What is still open, in a sentence for each.
  def summary
    { open_blockers:, open_children: }.filter_map do |key, cards|
      I18n.t(key, scope: 'commands.confirmation', count: cards.size) if cards.any?
    end.join(' ')
  end
end
