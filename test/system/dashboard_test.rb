# frozen_string_literal: true

require 'application_system_test_case'

class DashboardTest < ApplicationSystemTestCase
  test 'the production dashboard explains where changes are saved without a reset warning' do
    environment = Rails.env
    Dataset.create!(imported_at: Time.current)
    sign_in(page, users(:one))
    assert_text 'Your cards'
    Rails.env = 'production'
    visit root_path
    find('summary', text: 'Local changes only').click
    assert_text 'Changes are saved in Codaset'
    assert_no_text 'A full reset'
  ensure
    Rails.env = environment
  end

  test 'a saved multiline title survives delete confirmation' do
    user = User.create!(email_address: 'reader@example.test')
    card = Card.create!(title: "Repair\nprinter", type: :bug, creator: user)
    sign_in(page, user)
    visit edit_card_path(card)
    click_button 'Delete card'
    assert_selector 'dialog strong', text: 'Repair printer'
    click_button 'Delete permanently'
    assert_current_path cards_path
  end

  test 'the edit page says when its card is deleted elsewhere and offers no delete' do
    user = User.create!(email_address: 'reader@example.test')
    card = Card.create!(title: 'Repair printer', type: :bug, creator: user)
    sign_in(page, user)
    visit edit_card_path(card)
    assert_button 'Delete card'

    Card::Destroy.call(card:, actor: user, title_digest: Card::Destroy.title_digest(card))

    assert_selector '[role=alert]', text: 'This card was deleted or you no longer have access'
    assert_no_button 'Delete card'
  end

  test 'a rename in flight prevents deletion under the previous name' do
    user = User.create!(email_address: 'reader@example.test')
    card = Card.create!(title: 'Original', type: :bug, creator: user)
    sign_in(page, user)
    visit edit_card_path(card)
    click_button 'Delete card'
    assert_selector 'dialog strong', text: 'Original'

    rename = lambda do |route, _request|
      Card.connection_pool.with_connection { card.update!(title: 'Revised') }
    ensure
      route.continue
    end
    page.driver.with_playwright_page do |browser|
      browser.route("**#{card_path(card)}", rename, times: 1)
    end
    click_button 'Delete permanently'
    assert_field 'Title', with: 'Revised'
    click_button 'Delete card'
    assert_selector 'dialog strong', text: 'Revised'
  end

  test 'after a failed update the delete prompt follows renames without replacing the draft' do
    user = User.create!(email_address: 'reader@example.test')
    card = Card.create!(title: 'Original', type: :bug, creator: user)
    sign_in(page, user)
    visit edit_card_path(card)
    fill_in 'Title', with: '   '
    write_in 'card_description', 'Work in progress'
    click_button 'Save changes'
    assert_current_path card_path(card)
    assert_text "Title can't be blank"
    fill_in 'Title', with: 'Unsaved draft'
    click_button 'Delete card'
    assert_selector 'dialog strong', text: 'Original'
    card.update!(title: 'New saved name')
    assert_selector 'dialog strong', text: 'New saved name'
    click_button 'Cancel'
    assert_field 'Title', with: 'Unsaved draft'
    assert_equal 'Work in progress', written_in('card_description')
    click_button 'Delete card'
    click_button 'Delete permanently'
    assert_current_path cards_path
  end

  test 'a keyboard user can cancel or confirm deletion of a Codaset copy' do
    user = User.create!(email_address: 'reader@example.test')
    card = Card.create!(title: 'Repair printer', type: :bug, creator: user, assignee: user)
    card.create_source!(dataset: Dataset.create!(imported_at: Time.current), provider: 'github',
                        scope: 'example/printing', external_id: '42',
                        url: 'https://github.com/example/printing/issues/42')
    sign_in(page, user)
    check_layout
    click_link card.title
    click_link 'Edit card'
    find_button('Delete card').send_keys(:enter)
    assert_selector 'dialog[open] button:focus', text: 'Cancel'
    assert_text 'Repair printer'
    assert_text 'The original stays on GitHub.'
    check_layout
    find_button('Cancel').send_keys(:enter)
    assert_no_selector 'dialog[open]'
    assert_selector 'button:focus', text: 'Delete card'
    find_button('Delete card').send_keys(:enter)
    within('dialog') { find_button('Delete permanently').send_keys(:enter) }
    assert_current_path cards_path
    visit root_path
    assert_no_link card.title
    assert_no_link 'example/printing#42'
  end

  test 'switch a grouped list to categories across workflows, including open final cards' do
    user = User.create!(email_address: 'reader@example.test')
    team = Organisation.create!(name: 'Studio', creator: user)
    OrganisationMembership.create!(user:, organisation: team)
    engineering = Workflow.create!(organisation: team, name: 'Engineering')
    complete = engineering.statuses.create!(name: 'Complete', category: :done, position: 1,
                                            final: true, colour: 'green')
    project = Project.create!(name: 'Printing', organisation: team, default_workflow: engineering)
    card = Card.create!(title: 'Order tracking', type: :feature, organisation: team, project:,
                        creator: user, assignee: user, state: complete.id)
    url = 'https://app.shortcut.com/example/story/42'
    card.create_source!(dataset: Dataset.create!(imported_at: Time.current), provider: 'shortcut',
                        scope: 'example', external_id: '42', url:)
    Card.create!(title: 'Order paper', type: :chore, creator: user, assignee: user)

    sign_in(page, user)
    visit root_path(group: 'project', q: 'Order')
    find_link('Board', exact: true).send_keys(:enter)
    assert_current_path root_path(group: 'project', layout: 'board', q: 'Order')
    assert_no_link 'Ungroup projects'
    assert_equal ['Not started', 'Done'], all('main section h2 span', count: 2).map(&:text)
    assert_selector 'nav[data-card-views] a', text: 'Assigned to me'
    within('section', text: 'Order tracking') do
      assert_selector 'h2', text: 'Done'
      assert_text 'Complete'
      assert_text 'Engineering'
      assert_text 'Printing'
      assert_text 'Studio'
      assert_link 'sc-42', href: url
      assert_link 'Order tracking', href: card_path(card)
    end
    within('section', text: 'Order paper') do
      assert_selector 'h2', text: 'Not started'
      assert_text 'Simple to-do'
      assert_text 'No project'
    end
    check_layout
    click_link 'List', exact: true
    assert_current_path root_path(group: 'project', q: 'Order')
    assert_link 'Ungroup projects'
    click_link 'Board', exact: true
    find_link('Order paper').send_keys(:enter)
    click_link 'Edit card'
    fill_in 'Title', with: 'Order envelopes'
    click_button 'Save changes'
    click_button 'Advance to Done'
    within('card-undo') { click_on 'Undo' }
    assert_text I18n.t('cards.timeline.undo_move')
    visit root_path(layout: 'board')
    within('section', text: 'Not started') { assert_link 'Order envelopes' }
  end

  test 'browse across organisations by keyboard, group by project and edit the local copy' do
    user = User.create!(email_address: 'reader@example.test')
    team = Organisation.create!(name: 'Studio', creator: user)
    OrganisationMembership.create!(user:, organisation: team)
    project = Project.create!(name: 'Printing', organisation: team)
    card = Card.create!(title: 'Repair printer', type: :bug, organisation: team, project:,
                        creator: user, assignee: user)
    dataset = Dataset.create!(imported_at: Time.zone.local(2026, 12, 16, 8))
    url = 'https://github.com/example/printing/issues/42'
    card.create_source!(dataset:, provider: 'github', scope: 'example/printing',
                        external_id: '42', url:)
    personal = Card.create!(title: 'Order paper', type: :chore, creator: user, assignee: user)
    Card.create!(title: 'Order ink', type: :chore, creator: user, assignee: user,
                 organisation: team)

    sign_in(page, user)
    assert_link 'Repair printer', href: card_path(card)
    assert_link 'example/printing#42', href: url
    assert_text card.workflow.name
    assert_text card.status_label
    check_layout
    find('summary', text: 'Local changes only · Imported 16 Dec 2026, 08:00').send_keys(:enter)
    assert_text 'A full reset discards your edits and any cards you create.'
    find_link('Group by project').send_keys(:enter)
    within('details', text: 'Printing · Studio') { assert_link 'Repair printer' }
    within('details', text: 'No project') do
      within('li', text: 'Order paper') do
        assert_link href: organisation_path(personal.organisation)
      end
      within('li', text: 'Order ink') { assert_link 'Studio', href: organisation_path(team) }
    end
    check_layout

    find_link('Repair printer').send_keys(:enter)
    click_link 'Edit card'
    fill_in 'Title', with: 'Replace printer'
    click_button 'Save changes'
    assert_text 'Replace printer'
    visit root_path
    assert_link 'Replace printer', href: card_path(card)
    assert_link 'example/printing#42', href: url
  end

  test 'search spans presets and keeps filters when grouping or returning to a view' do
    user = User.create!(email_address: 'reader@example.test')
    team = Organisation.create!(name: 'Studio', creator: user)
    OrganisationMembership.create!(user:, organisation: team)
    project = Project.create!(name: 'Printing', organisation: team)
    Card.create!(title: 'Replace toner', type: :chore, creator: user, organisation: team,
                 description: 'Ink delivery', closed_at: Time.current)
    Card.create!(title: 'Ink cartridges', type: :chore, creator: user, organisation: team, project:)
    Card.create!(title: 'Ink samples', type: :chore, creator: user)

    sign_in(page, user)
    find('summary', text: 'Filters').send_keys(:enter)
    select 'Studio', from: 'Organisation'
    select 'No project', from: 'Project'
    fill_in 'Search all cards', with: 'ink'
    find_field('Search all cards').send_keys(:enter)
    assert_link 'Replace toner'
    assert_no_link 'Ink cartridges'
    assert_no_link 'Ink samples'
    assert_text 'Open and closed'
    check_layout
    find_link('Group by project').send_keys(:enter)
    within('details', text: 'No project') { assert_link 'Replace toner' }
    find('nav[data-card-views] a', text: 'All open').send_keys(:enter)
    assert_field 'Search all cards', with: ''
    assert_text 'No matching cards'
    find('nav[data-card-views] a', text: 'Closed').send_keys(:enter)
    within('details', text: 'No project') { assert_link 'Replace toner' }

    visit root_path(layout: 'board')
    %w[created open triage waiting ready in-progress recent closed assigned].each do |view|
      find("nav[data-card-views] a[href*='tab=#{view}']").send_keys(:enter)
      assert_current_path root_path(layout: 'board', tab: view)
    end
    page.driver.with_playwright_page do |browser|
      original = browser.viewport_size
      browser.set_viewport_size(width: 320, height: 568)
      find('summary', text: 'Views').click
      find('nav[data-card-views] a', text: 'All open').click
      find('summary', text: 'Filters').click
      select 'Printing', from: 'Project'
      click_button 'Apply filters'
      assert_link 'Ink cartridges'
      assert_no_link 'Ink samples'
      assert_current_path(/layout=board/)
    ensure
      browser.set_viewport_size(**original.symbolize_keys)
    end
  end

  private

    def check_layout
      page.driver.with_playwright_page do |browser|
        # The text a test waited for can be there before the stylesheets are.
        browser.wait_for_load_state(state: 'load')
        original = browser.viewport_size
        themes = %w[light dark]
        [[320, 568], [1920, 1080]].each do |width, height|
          browser.set_viewport_size(width:, height:)
          backgrounds = themes.map do |theme|
            browser.emulate_media(colorScheme: theme)
            assert_operator page.evaluate_script('document.documentElement.scrollWidth'), :<=, width
            page.evaluate_script('getComputedStyle(document.body).backgroundColor')
          end
          assert_not_equal(*backgrounds)
        end
      ensure
        browser.emulate_media(colorScheme: 'no-preference')
        browser.set_viewport_size(**original.symbolize_keys)
      end
    end
end
