# frozen_string_literal: true

require 'test_helper'

class PagesInstallTest < ActionDispatch::IntegrationTest
  test 'the install page is admin first with a writer side door and no GitHub call' do
    get workroom_install_path(owner: 'acme')

    assert_response :success
    assert_select 'h1', 'Connect acme repositories to Workroom'
    assert_select 'p.platform-note', 'Not an admin of acme? Send this page to one.'
    assert_select 'button[data-copy-link]', 'Copy link'
    assert_select 'a.button-primary[href=?]',
                  'https://github.com/apps/workroom-test/installations/new', 'Install on GitHub'
    assert_not_requested :any, /api\.github\.com/
  end

  test 'an owner that is not a GitHub login is not found' do
    get '/install/microsoft--security'

    assert_response :not_found

    get "/install/#{'a' * 40}"

    assert_response :not_found
  end
end
