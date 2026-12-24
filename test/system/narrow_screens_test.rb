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
    @doing = @workflow.statuses.create!(name: 'In progress', category: :in_progress,
                                        colour: 'amber', position: 2)
    @project = Project.create!(name: 'Customer onboarding portal', organisation: @organisation,
                               default_workflow: @workflow)

    # One card per tab, each with every column the tab shows: a long title, a long email and a
    # project name are what push a fixed-column table past 320px.
    card('Repair the printer that keeps jamming on the third floor every Monday', :bug,
         creator: @grace, assignee: @ada, status: @triage)
    card('Write the onboarding guide for new customers', :feature,
         creator: @ada, assignee: @grace, status: @doing)
  end

  test 'every tab of the organisation page fits a 320px screen' do
    sign_in(page, @ada)
    at_each_scheme(320, 568) do |scheme|
      TABS.each do |tab|
        visit organisation_path(@organisation, tab:)
        assert_selector 'tbody tr'
        assert_fits 320, "organisation #{tab} tab, #{scheme}"
      end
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

    def resize(width, height)
      page.driver.with_playwright_page { it.set_viewport_size(width:, height:) }
    end

    def computed(selector, property, pseudo = nil)
      page.evaluate_script(<<~JS)
        getComputedStyle(document.querySelector('#{selector}'), #{pseudo.to_json})['#{property}']
      JS
    end
end
