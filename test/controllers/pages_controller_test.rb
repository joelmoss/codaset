# frozen_string_literal: true

require 'test_helper'

class PagesControllerTest < ActionDispatch::IntegrationTest
  test 'workroom includes social sharing metadata' do
    get workroom_path

    assert_response :success
    assert_select 'meta[property="og:title"]',
                  content: Views::Pages::Workroom::PAGE_TITLE
    assert_select 'meta[property="og:description"]',
                  content: Views::Pages::Workroom::PAGE_DESCRIPTION
    assert_select 'meta[property="og:type"]', content: 'website'
    assert_select 'meta[property="og:url"]', content: 'http://www.example.com/workroom'
    assert_select 'meta[property="og:image"]',
                  content: 'http://www.example.com/images/workroom-social.png'
    assert_select 'meta[property="og:image:width"]', content: '1200'
    assert_select 'meta[property="og:image:height"]', content: '630'
    assert_select 'meta[property="og:image:alt"]',
                  content: Views::Pages::Workroom::SOCIAL_IMAGE_ALT

    assert_select 'meta[name="twitter:card"]', content: 'summary_large_image'
    assert_select 'meta[name="twitter:title"]',
                  content: Views::Pages::Workroom::PAGE_TITLE
    assert_select 'meta[name="twitter:description"]',
                  content: Views::Pages::Workroom::PAGE_DESCRIPTION
    assert_select 'meta[name="twitter:image"]',
                  content: 'http://www.example.com/images/workroom-social.png'
    assert_select 'meta[name="twitter:image:alt"]',
                  content: Views::Pages::Workroom::SOCIAL_IMAGE_ALT
  end
end
