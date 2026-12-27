# frozen_string_literal: true

require 'test_helper'

# Organisations and projects are rendered by name on a card page, so writing to one makes every
# such page stale. They signal on their own streams rather than through the cards they contain —
# see Sync::Streams for the arithmetic that makes fan-out unacceptable.
class Sync::ContainerSignalsTest < ActiveSupport::TestCase
  setup do
    Sync::Buffer.discard!
    Sync::Store.current.clear!
    @organisation = organisations(:acme)
    @project = Project.create!(name: 'Onboarding', organisation: @organisation)
    @card = Card.create!(title: 'Scoped', type: :feature, creator: users(:one),
                         organisation: @organisation, project: @project)
  end

  def head_for(name) = Sync::Stream.head([name])[name]

  test 'renaming an organisation bumps its own stream, not every card it contains' do
    name = Sync::Streams.for_organisation(@organisation.id)
    card_name = Sync::Streams.for_record(@card.id)
    before = head_for(card_name)

    @organisation.update!(name: 'Acme Renamed')

    assert_not_nil head_for(name), 'the organisation stream never moved'
    # The point of the design: one entry regardless of how many cards depend on it. Ten thousand
    # cards would otherwise mean ten thousand XADDs to change one word.
    assert_equal before, head_for(card_name)
  end

  test 'renaming a project bumps its own stream' do
    name = Sync::Streams.for_project(@project.id)

    @project.update!(name: 'Onboarding v2')

    assert_not_nil head_for(name)
  end

  # Every board renders project names — the organisation-wide one on each card, a project's board
  # and its own page in their headings — and every board subscribes through Sync::BoardChannel,
  # which streams only its viewer's organisation board streams. So the rename has to reach one of
  # those.
  test 'renaming a project signals every board in its organisation' do
    connected = Sync::Streams.for_user(users(:one))
    before = Sync::Stream.head(connected)

    @project.update!(name: 'Onboarding v2')

    assert_includes connected, Sync::Streams.for_organisation_board(@organisation.id)
    assert_not_equal before, Sync::Stream.head(connected),
                     'no stream a board subscribes to moved, so open boards keep the old name'
  end

  test 'deleting a project signals every card it detaches' do
    card_name = Sync::Streams.for_record(@card.id)
    before = head_for(card_name)

    # Without a signal these cards go silent — their pages keep showing a project that no longer
    # exists, and only a reload nobody knows they need would fix it.
    assert_predicate Projects::Destroy.call(project: @project, actor: nil), :ok?

    assert_not_equal before, head_for(card_name)
    assert_nil @card.reload.project_id
  end

  test 'destroying an organisation signals its cards, which destroy through the model' do
    card_name = Sync::Streams.for_record(@card.id)
    before = head_for(card_name)

    @organisation.destroy!

    # has_many :cards, dependent: :destroy goes through each record, so every card signals for
    # itself and the organisation needs nothing extra.
    assert_not_equal before, head_for(card_name)
  end

  test 'a card page subscribes to the card, its organisation and its project' do
    assert_equal [
      Sync::Streams.for_record(@card.id),
      Sync::Streams.for_children(@card.id),
      Sync::Streams.for_organisation(@organisation.id),
      Sync::Streams.for_project(@project.id)
    ], Sync::Streams.for_card_page(@card)
  end

  test 'a card with no project subscribes to its own stream and its organisation only' do
    personal = Card.create!(title: 'No home', type: :feature, creator: users(:one))

    assert_equal [Sync::Streams.for_record(personal.id), Sync::Streams.for_children(personal.id),
                  Sync::Streams.for_organisation(organisations(:personal_one).id)],
                 Sync::Streams.for_card_page(personal)
  end

  test 'a container stream is never one of the board collection streams' do
    # A card page listening on `cards:org:<id>` would refetch for every card in the organisation,
    # so one person dragging would cost everyone else a request per drop.
    board = Sync::Streams.for_user(users(:one))

    assert_not_includes board, Sync::Streams.for_organisation(@organisation.id)
    assert_not_includes board, Sync::Streams.for_project(@project.id)
  end
end
