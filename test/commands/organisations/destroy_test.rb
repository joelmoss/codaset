# frozen_string_literal: true

require 'test_helper'

# Deleting an organisation, which only its admins may do.
class Organisations::DestroyTest < ActiveSupport::TestCase
  setup do
    @acme = organisations(:acme)
  end

  def destroy(actor) = Organisations::Destroy.call(organisation: @acme, actor:)

  test 'a member who is not an admin is refused, even when members manage workflows' do
    @acme.update!(members_manage_workflows: true)

    assert_equal :delete_needs_admin, destroy(users(:two)).reason
    assert Organisation.exists?(@acme.id)
  end

  test 'nobody outside the organisation may delete it' do
    stranger = User.create!(email_address: 'stranger@example.com')

    assert_equal :delete_needs_admin, destroy(stranger).reason
  end

  # Each project is locked, with its workflows and cards, in the one lock order. Two in a row would
  # break it if they shared the command's ledger.
  test 'an admin deletes it, however many of its projects have cards' do
    cards = %w[Apollo Gemini Mercury].map do |name|
      project = Project.create!(name:, organisation: @acme)
      Card.create!(title: name, type: :bug, creator: users(:one), organisation: @acme, project:)
    end

    assert_predicate destroy(users(:one)), :ok?
    assert_not Organisation.exists?(@acme.id)
    assert_empty Card.where(id: cards)
  end
end
