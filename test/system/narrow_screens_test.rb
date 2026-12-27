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
        assert_selector 'tbody tr'
        assert_fits 320, "organisation #{tab} tab, #{scheme}"
      end

      visit cards_path(project_id: @project.id)
      assert_selector "#count-#{@doing.id}[data-over-limit]", text: '2 / 1'
      assert_selector 'article', text: 'Repair the printer'
      assert_board_fits 320, "board, #{scheme}"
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

  test 'a wide screen keeps the card table as a table, and a narrow one stacks it' do
    sign_in(page, @ada)
    visit organisation_path(@organisation, tab: 'created')
    original = page.driver.with_playwright_page(&:viewport_size)

    resize(1440, 900)
    assert_equal 'table-row', computed('thead tr', 'display')

    resize(320, 568)
    assert_equal 'none', computed('thead', 'display')
    assert_equal 'Project: ', computed('td[data-label="Project"]', 'content', '::before')
      .delete_prefix('"').delete_suffix('"')
  ensure
    resize(*original.symbolize_keys.values_at(:width, :height)) if original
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

    def resize(width, height)
      page.driver.with_playwright_page { it.set_viewport_size(width:, height:) }
    end

    def computed(selector, property, pseudo = nil)
      page.evaluate_script(<<~JS)
        getComputedStyle(document.querySelector('#{selector}'), #{pseudo.to_json})['#{property}']
      JS
    end
end
