# frozen_string_literal: true

# What a person has to see and agree to before a command goes ahead: today, the children still open
# when their parent is closed. A command that needs one is refused with it, and it says what to run
# to finish: `perform` is the command's endpoint (see CardConfirmationsController) and `params`
# what to post there.
#
# The digest covers exactly the cards shown. The page posts it back, so an answer given for one list
# is not taken for another. It is not a secret, and nothing but the page is told it: the API has no
# field for it, so an agent cannot answer for the person it works for.
Card::Confirmation = Data.define(:perform, :params, :open_children) do
  def self.digest(card_ids) = Digest::SHA256.hexdigest(card_ids.sort.join(','))

  def needed? = open_children.any?
  def digest = self.class.digest(open_children.map(&:id))
  def query = { perform:, **params }.compact
end
