# frozen_string_literal: true

require 'application_system_test_case'

# The sessions layout's narrow-screen change (design D18 as amended by the owner; eng R36, R39):
# from 600px wide the Codaset mark sits beside the content exactly as before; below it the mark
# (40px) sits above the content, nothing overflows sideways, and a page taller than the screen
# scrolls instead of being clipped.
class SessionsLayoutTest < ApplicationSystemTestCase
  test 'sign-in pages keep the mark beside the content from 600px' do
    [[1280, 800], [600, 800]].each do |width, height|
      resize(width, height)
      each_sessions_page do |name|
        mark = box('.mark')
        heading = box('h1')

        assert_operator mark['right'], :<=, heading['left'], "#{name} at #{width}px: mark beside"
      end
    end
  end

  test 'below 600px the mark sits above the content, 40px tall, with no sideways overflow' do
    [[599, 800], [390, 844]].each do |width, height|
      resize(width, height)
      each_sessions_page do |name|
        mark = box('.mark')
        heading = box('h1')

        assert_operator mark['bottom'], :<=, heading['top'], "#{name} at #{width}px: mark above"
        assert_in_delta 40, mark['height'], 1, "#{name} at #{width}px: mark height"
        assert_operator page.evaluate_script('document.documentElement.scrollWidth'), :<=, width,
                        "#{name} at #{width}px: no horizontal overflow"
      end
    end
  end

  test 'a page taller than the screen scrolls instead of clipping' do
    resize(390, 420)
    visit '/workroom/sign-in/unknown-attempt'

    assert_operator box('h1')['top'], :>=, 0
    assert_operator page.evaluate_script('document.documentElement.scrollHeight'), :>=,
                    box('main')['bottom']
  end

  private

    def resize(width, height)
      page.driver.with_playwright_page { it.set_viewport_size(width:, height:) }
    end

    def box(selector)
      page.evaluate_script("document.querySelector('#{selector}').getBoundingClientRect().toJSON()")
    end

    # The existing sign-in and code pages (WIP on) and the Workroom outcome page.
    def each_sessions_page
      visit '/session/new'
      yield 'sign-in'

      fill_in 'email_address', with: "layout-#{SecureRandom.hex(4)}@codaset.test"
      click_on 'Email me a code'
      assert_selector 'h1', text: 'Check your email'
      yield 'verify'

      visit '/workroom/sign-in/unknown-attempt'
      assert_selector 'h1', text: 'This sign-in link has expired'
      yield 'workroom outcome'
    end
end
