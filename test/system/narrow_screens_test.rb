# frozen_string_literal: true

require 'application_system_test_case'

# The smallest screen the app supports is 320px wide. A page may scroll down, never sideways.
class NarrowScreensTest < ApplicationSystemTestCase
  TABS = %w[triage assigned created].freeze

  setup do
    @ada = User.create!(email_address: 'ada.lovelace.long-address@example-organisation.com')
    @grace = User.create!(email_address: 'grace.hopper.long-address@example-organisation.com')
    @organisation = Organisation.create!(name: 'Acme Widgets International', creator: @ada)
    [@ada, @grace].each { OrganisationMembership.create!(user: it, organisation: @organisation) }
    @workflow = Workflow.create!(organisation: @organisation, name: 'Delivery')
    @triage = @workflow.statuses.create!(name: 'Needs triage', category: :triage, colour: 'grey',
                                         position: 1)
    # A limit that only warns, so the board can be past it.
    @doing = @workflow.statuses.create!(name: 'In progress', category: :in_progress,
                                        colour: 'amber', position: 2, card_limit: 1)
    @project = Project.create!(name: 'Customer onboarding portal', organisation: @organisation,
                               default_workflow: @workflow)

    # A card for each tab, each with every column the tab shows: a long title, a long email and
    # a project name are what push a fixed-column table past 320px. Two in progress put that
    # column over its limit.
    card('Repair the printer that keeps jamming on the third floor every Monday', :bug,
         creator: @grace, assignee: @ada, status: @triage)
    card('Write the onboarding guide for new customers', :feature,
         creator: @ada, assignee: @grace, status: @doing)
    card('Tidy the continuous integration configuration', :chore,
         creator: @ada, assignee: @grace, status: @doing)
  end

  # Each page is measured only once what makes it wide is on it, so an empty page can't pass.
  test 'the organisation page and a board fit a 320px screen' do
    sign_in(page, @ada)
    at_each_scheme(320, 568) do |scheme|
      TABS.each do |tab|
        visit organisation_path(@organisation, tab:)
        assert_selector 'main li[id^=card_]'
        assert_no_selector '#place-summary[open]'
        assert_fits 320, "organisation #{tab} view, #{scheme}"
      end
      { organisation_path(@organisation) => @project.name,
        organisation_project_path(@organisation, @project) => @doing.name }.each do |path, text|
        visit path
        find('#place-summary > summary').click
        assert_selector('#place-summary li', text:)
        assert_fits 320, "#{path} summary, #{scheme}"
      end

      { organisations_path => 'Create organisation',
        edit_organisation_path(@organisation) => 'Name',
        settings_organisation_path(@organisation, 'members') => @grace.email_address,
        settings_organisation_path(@organisation, 'delete') => 'Type',
        edit_organisation_project_path(@organisation, @project) => 'Code',
        settings_organisation_project_path(@organisation, @project, 'admins') => 'Admins',
        settings_organisation_project_path(@organisation, @project, 'workflows') => 'Delivery' }
        .each do |path, text|
        visit path
        assert_selector('main', text:)
        assert_fits 320, "#{path}, #{scheme}"
      end

      visit cards_path(project_id: @project.id)
      assert_selector "#count-#{@doing.id}[data-over-limit]", text: '2 / 1'
      assert_selector 'article', text: 'Repair the printer'
      assert_board_fits 320, "board, #{scheme}"
      find('#board-filters > summary').click
      assert_link I18n.t('cards.blocked_filter.only_no')
      assert_board_fits 320, "board filters, #{scheme}"
      find('#board-filters > summary').send_keys(:escape)
      assert_no_selector '#board-filters[open]'
    end
  end

  test 'a long name leaves the heading its room on a tablet' do
    @project.update!(name: 'Customer onboarding and billing platform rebuild')
    sign_in(page, @ada)
    at_each_scheme(560, 800) do |scheme|
      visit organisation_project_path(@organisation, @project)
      assert_selector 'h1', text: 'All open'
      lines = page.evaluate_script(<<~JS)
        (() => {
          const range = document.createRange()
          range.selectNodeContents(document.querySelector('main h1'))
          return new Set([...range.getClientRects()].map(box => Math.round(box.top))).size
        })()
      JS
      assert_equal 1, lines, "the heading wraps, #{scheme}"
      assert_fits 560, "long project name, #{scheme}"
    end
  end

  test "a board's filters are all in reach on a phone held sideways" do
    sign_in(page, @ada)
    [[667, 331], [480, 320], [320, 480]].each do |width, height|
      at_each_scheme(width, height) do
        visit cards_path(project_id: @project.id)
        find('#board-filters > summary').click
        last = find_link(I18n.t('cards.blocked_filter.only_no'))
        box = last.evaluate_script('this.getBoundingClientRect().toJSON()')
        assert_operator box['bottom'], :<=, height
        assert_operator box['left'], :>=, 0
        assert_operator box['right'], :<=, width
      end
    end
  end

  test 'the pages a card is written on fit a 320px screen' do
    card = Card.find_by!(type: :bug)
    card.update!(description: "| a | wide | table |\n| - | - | - |\n| #{'long' * 20} | b | c |")
    sign_in(page, @ada)
    at_each_scheme(320, 568) do |scheme|
      { new: new_card_path(organisation_id: @organisation.id, project_id: @project.id),
        edit: edit_card_path(card), child: new_card_child_path(card) }.each do |name, path|
        visit path
        assert_selector 'markdown-editor [contenteditable=true]'
        assert_fits 320, "#{name} card, #{scheme}"
      end
    end
  end

  test 'Expand gives the description more room on a small phone' do
    sign_in(page, @ada)
    at_each_scheme(320, 568) do
      visit new_card_path(organisation_id: @organisation.id, project_id: @project.id)
      assert_selector 'markdown-editor [contenteditable=true]'
      height = 'document.querySelector("markdown-editor [data-target=text]").clientHeight'
      before = page.evaluate_script(height)
      click_button 'Expand'
      assert_operator page.evaluate_script(height), :>, before
      assert_fits 320, 'expanded new card'
    end
  end

  private

    def card(title, type, creator:, assignee:, status:)
      Card.create!(title:, type:, creator:, assignee:, organisation: @organisation,
                   project: @project, state: status.id)
    end

    def at_each_scheme(width, height)
      page.driver.with_playwright_page do |browser|
        original = browser.viewport_size
        browser.set_viewport_size(width:, height:)
        %w[light dark].each do |scheme|
          browser.emulate_media(colorScheme: scheme)
          yield scheme
        end
      ensure
        browser.emulate_media(colorScheme: 'no-preference')
        browser.set_viewport_size(**original.symbolize_keys)
      end
    end

    def assert_fits(width, message)
      assert_operator page.evaluate_script('document.documentElement.scrollWidth'), :<=, width,
                      "#{message}: the page scrolls sideways"
    end

    # The board page hides its own overflow, so its scrollWidth is always the screen's and can't
    # show a fault. Its columns scroll sideways inside `kanban-board` by design; anything else
    # that reaches past the screen's edge is cut off. An element with no area shows nothing, such as
    # the toast list, empty until a toast arrives.
    def assert_board_fits(width, message)
      strip = page.evaluate_script(<<~JS)
        (() => {
          const board = document.querySelector('kanban-board')
          return { overflow: getComputedStyle(board).overflowX,
                   scrolls: board.scrollWidth > board.clientWidth }
        })()
      JS
      assert_includes %w[auto scroll], strip['overflow'], "#{message}: the columns can't scroll"
      assert strip['scrolls'], "#{message}: the columns should overflow their strip at this width"

      clipped = page.evaluate_script(<<~JS)
        [...document.body.querySelectorAll('*')]
          .filter(el => !el.closest('kanban-board'))
          .filter(el => {
            const box = el.getBoundingClientRect()
            return box.width > 0 && box.height > 0 && box.right > #{width} + 0.5
          })
          .map(el => el.tagName.toLowerCase() + (el.id ? '#' + el.id : ''))
      JS
      assert_empty clipped, "#{message}: cut off at the screen's edge"
    end
end
