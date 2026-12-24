# frozen_string_literal: true

require 'application_system_test_case'

# A column past a limit that only warns says so in its count. The colour has to come from a token
# the board page loads: one that resolves to nothing leaves the count in plain text colour.
class ColumnLimitCountTest < ApplicationSystemTestCase
  setup do
    @ada = User.create!(email_address: 'ada@example.test')
    @organisation = Organisation.create!(name: 'Acme', creator: @ada)
    OrganisationMembership.create!(user: @ada, organisation: @organisation)
    workflow = Workflow.create!(organisation: @organisation, name: 'Delivery')
    @todo = workflow.statuses.create!(name: 'To do', category: :not_started, colour: 'grey',
                                      position: 1)
    @doing = workflow.statuses.create!(name: 'Doing', category: :in_progress, colour: 'amber',
                                       position: 2, card_limit: 1)
    @project = Project.create!(name: 'Website', organisation: @organisation,
                               default_workflow: workflow)
    [@todo, @doing, @doing].each_with_index do |status, index|
      Card.create!(title: "Card #{index}", type: :chore, creator: @ada,
                   organisation: @organisation, project: @project, state: status.id)
    end
  end

  test 'an over-limit count wears the warning colour, in light and dark' do
    sign_in(page, @ada)
    visit cards_path(project_id: @project.id)
    over = "#count-#{@doing.id}"
    assert_selector "#{over}[data-over-limit]", text: '2 / 1'

    page.driver.with_playwright_page do |browser|
      %w[light dark].each do |scheme|
        browser.emulate_media(colorScheme: scheme)
        warning = token_colour('--warning', within: over)

        assert_equal warning, style(over, 'color'), "#{scheme}: over-limit count"
        assert_not_equal warning, style("#count-#{@todo.id}", 'color'), "#{scheme}: plain count"
        assert_equal '600', style(over, 'font-weight'), "#{scheme}: not colour alone"
      end
    ensure
      browser.emulate_media(colorScheme: 'no-preference')
    end
  end

  private

    def style(selector, property)
      page.evaluate_script(<<~JS)
        getComputedStyle(document.querySelector('#{selector}')).getPropertyValue('#{property}')
      JS
    end

    # What `var(name)` resolves to beside the element, as a computed colour. An undefined token
    # resolves to an empty string, which fails the comparison rather than matching by accident.
    def token_colour(name, within:)
      page.evaluate_script(<<~JS)
        (() => {
          const probe = document.createElement('span')
          probe.style.color = 'var(#{name}, transparent)'
          document.querySelector('#{within}').parentElement.append(probe)
          const colour = getComputedStyle(probe).color
          probe.remove()
          return colour === 'rgba(0, 0, 0, 0)' ? '' : colour
        })()
      JS
    end
end
