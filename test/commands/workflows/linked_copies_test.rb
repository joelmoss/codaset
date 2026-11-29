# frozen_string_literal: true

require 'test_helper'

# Sharing a workflow with another organisation through a linked copy (ADR 0004, #89). User one is
# in their personal organisation and Acme; user two is in Acme and Globex.
class Workflows::LinkedCopiesTest < ActiveSupport::TestCase
  setup do
    @joel = users(:one)
    @acme = organisations(:acme)
    @personal = workflows(:personal_one_todo)
  end

  def link(workflow = @personal, into: @acme, actor: @joel)
    Workflows::LinkCopy.call(workflow:, organisation: into, actor:)
  end

  def share(workflow = @personal, sharing = 'organisations')
    Workflows::SetSharing.call(workflow:, actor: @joel, sharing:).tap { assert_predicate it, :ok? }
  end

  def card_on(status, organisation: @acme)
    Card.create!(title: 'Piece', type: :feature, creator: @joel, organisation:,
                 starting_workflow_id: status.workflow_id, state: status.id)
  end

  test "Joel's personal workflow, shared with his organisations, can be linked into Acme" do
    share

    result = link
    copy = result.value

    assert_predicate result, :ok?
    assert_equal @acme, copy.organisation
    assert_equal @personal, copy.source
    assert_predicate copy, :linked?
    assert_equal ['To do', 'Done'], copy.statuses.in_board_order.map(&:name)
    assert_equal I18n.t('workflow_events.link_copy', source: 'Simple to-do',
                                                     organisation: @personal.organisation.name),
                 copy.events.first.description
  end

  test 'a private workflow cannot be linked, nor one from an organisation the actor is not in' do
    assert_equal :workflow_not_shared, link.reason

    share
    assert_equal :workflow_not_shared,
                 link(into: organisations(:globex), actor: users(:two)).reason
  end

  test 'a public workflow can be linked by anyone into an organisation they belong to' do
    share(@personal, 'public')

    assert_predicate link(into: organisations(:globex), actor: users(:two)), :ok?
    assert_equal :not_a_member, link(into: organisations(:globex)).reason
  end

  test 'a workflow is not linked into its own organisation' do
    share

    assert_equal :same_organisation, link(into: @personal.organisation).reason
  end

  test 'a copy carries rules and roles, but not who holds them' do
    editorial = workflows(:acme_editorial)
    share(editorial)
    copy = link(editorial, into: organisations(:personal_one)).value

    assert_predicate copy, :restricted?
    assert_equal editorial.allowed_moves.count, copy.allowed_moves.count
    assert_equal ['Legal'], copy.statuses.find_by!(name: 'Scheduled').roles.map(&:name)
    assert_empty RoleHolder.where(role: copy.roles)
  end

  test 'renaming a status in the source offers Acme an update, with a preview of its cards' do
    share
    copy = link.value
    card_on(copy.statuses.find_by!(name: 'To do'))
    assert_not copy.update_offered?

    Workflows::RenameStatus.call(workflow: @personal, actor: @joel,
                                 status_id: status_named(@personal, 'To do').id, name: 'Next')

    assert_predicate copy.reload, :update_offered?
    update = Workflow::Update.new(copy)
    assert_equal([['To do', 'Next', 1]], update.rows.map { [it.from.name, it.to.name, it.count] })
    assert_equal [I18n.t('workflow_events.rename_status', from: 'To do', to: 'Next')],
                 update.changes.map(&:description)
  end

  test 'accepting an update brings the copy level with its source and keeps its own colours' do
    share
    copy = link.value
    todo = copy.statuses.find_by!(name: 'To do')
    Workflows::RecolourStatus.call(workflow: copy, actor: @joel, status_id: todo.id,
                                   colour: 'pink')
    Workflows::RenameStatus.call(workflow: @personal, actor: @joel,
                                 status_id: status_named(@personal, 'To do').id, name: 'Next')
    Workflows::AddStatus.call(workflow: @personal, actor: @joel, name: 'Doing',
                              category: 'in_progress', stage_id: nil)

    result = Workflows::AcceptUpdate.call(workflow: copy, actor: @joel,
                                          version: @personal.reload.version)

    assert_predicate result, :ok?
    assert_equal %w[Next Done Doing].sort, copy.statuses.active.map(&:name).sort
    assert_equal 'pink', todo.reload.colour
    assert_equal 'Next', todo.name
    assert_not copy.reload.update_offered?
    assert_equal @personal.version, copy.source_version
  end

  test 'an update that removed a status moves its cards where the preview said' do
    share
    copy = link.value
    Workflows::AddStatus.call(workflow: @personal, actor: @joel, name: 'Doing',
                              category: 'in_progress', stage_id: nil)
    Workflows::AcceptUpdate.call(workflow: copy, actor: @joel, version: @personal.reload.version)
    card = card_on(copy.statuses.find_by!(name: 'Doing'))
    Workflows::DeleteStatus.call(workflow: @personal, actor: @joel,
                                 status_id: status_named(@personal, 'Doing').id,
                                 destination_id: nil)

    update = Workflow::Update.new(copy.reload)
    assert_equal([['Doing', 'To do']], update.rows.map { [it.from.name, it.to.name] })
    Workflows::AcceptUpdate.call(workflow: copy, actor: @joel, version: @personal.reload.version)

    assert_equal 'To do', card.reload.status.name
    assert_equal copy, card.status.workflow
  end

  test "what changed leaves out the source organisation's own business, such as role holders" do
    editorial = workflows(:acme_editorial)
    share(editorial)
    copy = link(editorial, into: organisations(:personal_one)).value
    Workflows::SetRoleHolder.call(workflow: editorial, actor: @joel,
                                  role_id: roles(:editorial_legal).id, user_id: users(:two).id,
                                  held: true)
    assert_not copy.reload.update_offered?

    Workflows::RenameWorkflow.call(workflow: editorial, actor: @joel, name: 'Magazine')
    Workflows::SetRoleHolder.call(workflow: editorial, actor: @joel,
                                  role_id: roles(:editorial_legal).id, user_id: users(:two).id,
                                  held: false)

    assert_equal [I18n.t('workflow_events.rename_workflow', from: 'Editorial', to: 'Magazine')],
                 Workflow::Update.new(copy.reload).changes.map(&:description)
  end

  test "an update sends a deleted status's cards where the source sent its own" do
    share
    copy = link.value
    Workflows::AddStatus.call(workflow: @personal, actor: @joel, name: 'Doing',
                              category: 'in_progress', stage_id: nil)
    Workflows::AcceptUpdate.call(workflow: copy, actor: @joel, version: @personal.reload.version)
    card_on(status_named(@personal, 'Doing'), organisation: @personal.organisation)
    card = card_on(copy.statuses.find_by!(name: 'Doing'))
    Workflows::DeleteStatus.call(workflow: @personal, actor: @joel,
                                 status_id: status_named(@personal, 'Doing').id,
                                 destination_id: status_named(@personal, 'Done').id)

    Workflows::AcceptUpdate.call(workflow: copy, actor: @joel, version: @personal.reload.version)

    assert_equal 'Done', card.reload.status.name
  end

  test 'an update previewed at one version is refused once the source moves on' do
    share
    copy = link.value
    Workflows::RenameWorkflow.call(workflow: @personal, actor: @joel, name: 'Mine')
    previewed = @personal.reload.version
    Workflows::RenameWorkflow.call(workflow: @personal, actor: @joel, name: 'Ours')

    assert_equal :update_moved_on,
                 Workflows::AcceptUpdate.call(workflow: copy, actor: @joel,
                                              version: previewed).reason
  end

  # The copy is locked by Workflows::Command; the source has to be too, or an edit committing to it
  # between the version check and the copy of its parts applies changes nobody previewed. Both in
  # id order (ADR 0005): the copy to write it, the source shared, so other copies can accept too.
  test 'accepting an update holds the source row locked before reading its version and parts' do
    share
    copy = link.value
    Workflows::RenameWorkflow.call(workflow: @personal, actor: @joel, name: 'Mine')
    queries = []
    record = ->(*, payload) { queries << payload[:sql] }

    result = ActiveSupport::Notifications.subscribed(record, 'sql.active_record') do
      Workflows::AcceptUpdate.call(workflow: copy, actor: @joel, version: @personal.reload.version)
    end

    assert_predicate result, :ok?
    source_lock = queries.index { it.match?(/FROM "workflows".*FOR SHARE/m) }
    copy_lock = queries.index { it.match?(/FROM "workflows".*FOR NO KEY UPDATE/m) }
    assert source_lock && copy_lock, 'expected the copy and the source to be locked'
    parts = /FROM "(stages|statuses|outcomes|roles|workflow_events)"/
    first_part = queries.index { it.match?(parts) }
    assert_operator source_lock, :<, first_part, 'a part was read before the source was locked'
    assert_equal @personal.version, copy.reload.source_version
  end

  test 'a linked copy cannot be edited, except its colours and who holds its roles' do
    share
    copy = link.value
    todo = copy.statuses.find_by!(name: 'To do')

    refused = Workflows::RenameStatus.call(workflow: copy, actor: @joel, status_id: todo.id,
                                           name: 'Next')
    assert_equal :linked_copy, refused.reason
    assert_predicate Workflows::RecolourStatus.call(workflow: copy, actor: @joel,
                                                    status_id: todo.id, colour: 'red'), :ok?
    role = Workflows::AddRole.call(workflow: copy, actor: @joel, name: 'Legal')
    assert_equal :linked_copy, role.reason
  end

  test 'a linked copy cannot change its sharing while linked' do
    share
    copy = link.value

    refused = Workflows::SetSharing.call(workflow: copy, actor: @joel, sharing: 'public')

    assert_equal :linked_copy, refused.reason
    assert_predicate copy.reload, :sharing_private?
  end

  test "a linked copy's colours and role holders are its own, and never count a version" do
    editorial = workflows(:acme_editorial)
    share(editorial)
    copy = link(editorial, into: organisations(:personal_one)).value
    version = copy.version

    Workflows::RecolourStatus.call(workflow: copy, actor: @joel, colour: 'red',
                                   status_id: copy.statuses.find_by!(name: 'Drafting').id)
    Workflows::SetRoleHolder.call(workflow: copy, actor: @joel, user_id: @joel.id, held: true,
                                  role_id: copy.roles.find_by!(name: 'Legal').id)

    assert_equal version, copy.reload.version
    assert_equal [nil, nil], copy.events.limit(2).map(&:version)
  end

  test "recolouring a source's status counts a version, so its copies are offered it" do
    share
    copy = link.value

    Workflows::RecolourStatus.call(workflow: @personal, actor: @joel, colour: 'red',
                                   status_id: status_named(@personal, 'To do').id)

    assert_predicate copy.reload, :update_offered?
  end

  test 'detaching ends the link, and the copy can then be edited freely' do
    share
    copy = link.value

    assert_predicate Workflows::Detach.call(workflow: copy, actor: @joel), :ok?
    assert_not copy.reload.linked?
    assert_predicate Workflows::RenameWorkflow.call(workflow: copy, actor: @joel, name: 'Ours'),
                     :ok?
  end

  test 'only those who manage workflows accept an update or detach' do
    share
    copy = link.value
    Workflows::RenameWorkflow.call(workflow: @personal, actor: @joel, name: 'Mine')

    assert_equal :not_workflow_manager,
                 Workflows::Detach.call(workflow: copy, actor: users(:two)).reason
    assert_equal :not_workflow_manager,
                 Workflows::AcceptUpdate.call(workflow: copy, actor: users(:two),
                                              version: @personal.reload.version).reason
  end

  test 'copying a linked copy links to its original source; copying a detached one, to it' do
    share
    copy = link.value
    # No command can share a linked copy (it may change only its colours and role holders), but
    # LinkCopy still links a copy of one to its original source should one ever be shared.
    copy.update!(sharing: :public)

    again = link(copy, into: organisations(:globex), actor: users(:two)).value
    assert_equal @personal, again.source
    assert_equal copy.source_version, again.source_version

    Workflows::Detach.call(workflow: copy, actor: @joel)
    third = link(copy.reload, into: organisations(:personal_two), actor: users(:two)).value
    assert_equal copy, third.source
  end

  test 'a linked copy outlives its source: archived, made private or its organisation gone' do
    share
    copy = link.value
    Workflows::RenameWorkflow.call(workflow: @personal, actor: @joel, name: 'Mine')
    assert_predicate copy.reload, :update_offered?

    share(@personal, 'private')
    assert_not copy.reload.update_offered?

    share
    @personal.update!(archived_at: Time.current)
    assert_not copy.reload.update_offered?

    @personal.destroy!
    copy.reload
    assert_predicate copy, :linked?
    assert_nil copy.source
    assert_not copy.update_offered?
    assert_predicate Workflows::Detach.call(workflow: copy, actor: @joel), :ok?
  end

  test 'a Codaset template change is offered to every linked copy' do
    template = Workflow::Template.fetch(:team_kanban).workflow
    copies = [organisations(:acme), organisations(:globex)].map do |organisation|
      Workflows::LinkCopy.call(workflow: template, organisation:, actor: nil).value
    end
    assert_predicate template, :sharing_public?
    assert_predicate template.organisation, :codaset?

    Workflows::RenameStatus.call(workflow: template, actor: nil,
                                 status_id: status_named(template, 'Ready').id, name: 'Up next')

    assert(copies.all? { it.reload.update_offered? })
  end
end
