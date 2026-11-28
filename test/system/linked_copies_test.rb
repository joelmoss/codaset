# frozen_string_literal: true

require 'application_system_test_case'

# Issue #89's first "Done when", in a real browser: Joel's personal workflow, shared with his
# organisations, is linked into Acme from the gallery; renaming a status in the source offers Acme
# an update with a preview of its cards, which Joel accepts. The linked copy's editor keeps its
# colours live and the rest locked.
class LinkedCopiesTest < ApplicationSystemTestCase
  setup do
    @joel = User.create!(email_address: 'joel@example.com')
    @acme = Organisation.create!(name: 'Acme', creator: @joel)
    OrganisationMembership.create!(user: @joel, organisation: @acme, admin: true)
    @source = Workflow::Template.fetch(:team_kanban).create_for!(
      organisation: @joel.personal_organisation, name: 'Joel’s flow', sharing: :organisations
    )
  end

  test 'a shared personal workflow is linked into Acme and its rename offered as an update' do
    sign_in(page, @joel)
    visit new_linked_copy_path(organisation_id: @acme.id)
    find('[data-gallery-option]', text: 'Joel’s flow').click
    click_on 'Add to Acme'

    assert_text 'Linked to Joel’s flow from Personal'
    copy = @acme.workflows.find_by!(source: @source)
    project = Project.create!(name: 'Site', organisation: @acme, default_workflow: copy)
    Card.create!(title: 'Hero', type: :feature, creator: @joel, organisation: @acme, project:,
                 state: copy.statuses.find_by!(name: 'Ready').id)
    assert_selector "form[data-edit=rename_status] fieldset[disabled] input[value='Ready']"

    Workflows::RenameStatus.call(workflow: @source, actor: @joel,
                                 status_id: @source.statuses.find_by!(name: 'Ready').id,
                                 name: 'Up next')
    click_on "Review version #{@source.reload.version}"

    within('[data-changes]') { assert_text 'Renamed Ready to Up next' }
    assert_selector 'tr', text: /Ready\s*→\s*Up next\s*1/
    click_on "Accept version #{@source.version}"

    assert_selector "input[value='Up next']"
    assert_text "Up to date at version #{@source.version}"
  end
end
