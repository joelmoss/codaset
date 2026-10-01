# frozen_string_literal: true

require 'test_helper'

module Workroom
  class AccountControllerTest < ActionDispatch::IntegrationTest
    setup do
      @user = users(:one)
      broker_identity(@user)
    end

    test 'signed out: the Workroom sign-in entry, not a 500' do
      get workroom_account_path(repository: 'acme/api')

      assert_redirected_to workroom_sign_in_result_path
      follow_redirect!

      assert_response :success
      assert_select 'h1', 'Sign in to manage Workroom access'
      assert_select 'a[href=?]', workroom_sign_in_path, 'Sign in with GitHub'
    end

    test 'lists Macs with their workroom counts and one Remove button each' do
      sign_in_as(@user)
      device = broker_device(@user, client: 'Workroom/2.1.0 (nightly; build 4321)')
      broker_grant(device:)
      broker_grant(device:, state: 'suspended', state_reason: 'sign_in')

      get workroom_account_path

      assert_select 'h1', 'Workroom access'
      assert_select 'li strong', device.name
      assert_select 'li span', /\AWorkroom Nightly 2\.1\.0 \(4321\) · .*2 remote workrooms/
      assert_select "button[data-dialog='remove-#{device.id}']", 'Remove…'
      assert_select "dialog#remove-#{device.id} button[autofocus]", 'Cancel'
      assert_select "dialog#remove-#{device.id} button[data-variant=danger]",
                    'Sign out and cut off GitHub access'
    end

    test 'empty state points at Workroom' do
      sign_in_as(@user)
      get workroom_account_path

      assert_select 'p', /No Macs yet/
      assert_select 'a[href=?]', workroom_path, 'Get Workroom'
    end

    test 'signing a Mac out keeps its workrooms; the row says so' do
      sign_in_as(@user)
      device = broker_device(@user)
      broker_grant(device:)

      delete workroom_account_device_path(device), params: { scope: 'sign_out' }
      follow_redirect!

      assert_select 'li span', /Signed out .* its 1 remote workroom keeps its GitHub access/
    end

    test 'cutting a Mac off says cutting off, then cut off' do
      sign_in_as(@user)
      device = broker_device(@user)
      grant = broker_grant(device:)
      token = issue_token(grant)

      delete workroom_account_device_path(device), params: { scope: 'cut_off' }
      follow_redirect!

      assert_select 'li span', /cutting off 1 remote workroom/

      token.update!(revoked_at: Time.current)
      get workroom_account_path

      assert_select 'li span', /1 remote workroom cut off from GitHub/
    end

    test "cannot remove another user's Mac" do
      sign_in_as(@user)
      other = broker_device(users(:two))

      delete workroom_account_device_path(other), params: { scope: 'cut_off' }

      assert_not other.reload.removed?
    end

    test '?repository= only fills the field; checking is a POST' do
      sign_in_as(@user)
      get workroom_account_path(repository: 'acme/api')

      assert_select 'input#repository[value=?]', 'acme/api'
      assert_select 'output', ''
    end

    test 'a check shows the result line' do
      sign_in_as(@user)
      stub_installation_lookup
      stub_request(:get, "#{GITHUB_API}/repos/acme/api").to_return(
        headers: json_headers,
        body: { id: 4242, full_name: 'acme/api', permissions: { push: true } }.to_json
      )
      stub_mint
      stub_revoke

      post workroom_account_check_path, params: { repository: 'acme/api' }

      assert_select 'output', 'acme/api is ready for remote workrooms.'
    end

    test 'a malformed repository asks for owner/name' do
      sign_in_as(@user)
      post workroom_account_check_path, params: { repository: 'nope' }

      assert_select 'output', 'Enter a repository as owner/name.'
    end

    test 'sign out ends the session' do
      sign_in_as(@user)
      delete workroom_session_path

      assert_redirected_to workroom_account_path
      follow_redirect!
      follow_redirect!

      assert_select 'h1', 'Sign in to manage Workroom access'
    end
  end
end
