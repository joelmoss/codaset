# frozen_string_literal: true

require 'test_helper'

class Oauth::ConnectionsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @client = Doorkeeper::Application.create!(name: 'Claude',
                                              redirect_uri: 'https://claude.example/callback',
                                              scopes: 'read cards:write comments:write',
                                              confidential: false)
    @mine = grant(users(:one), 'read cards:write')
    @theirs = grant(users(:two), 'read')
    sign_in_as(users(:one))
  end

  test 'lists only my connected apps, each with its permissions' do
    get oauth_connections_path

    assert_response :success
    assert_select '[data-grant]', count: 1
    assert_select "[data-grant='#{@mine.id}'] h2", text: 'Claude'
    assert_select "[data-grant='#{@mine.id}'] [data-scope]", count: 2
    assert_select 'button[aria-label="Disconnect Claude"]'
  end

  test 'says so when no app is connected' do
    sign_out
    sign_in_as(users(:two))
    Oauth::Grant.revoke!(users(:two), @theirs.id.to_s)

    get oauth_connections_path

    assert_select '[data-empty]', text: /No apps are connected/
  end

  test 'disconnecting removes the app and says what happened' do
    delete oauth_connection_path(@mine.id)

    assert_redirected_to oauth_connections_path
    assert_response :see_other
    assert_empty Oauth::Grant.for_user(users(:one)).to_a
    follow_redirect!
    assert_select '[data-grant]', count: 0
    assert_match 'App disconnected', response.body
  end

  test "somebody else's app cannot be disconnected" do
    delete oauth_connection_path(@theirs.id)

    assert_response :not_found
    assert_equal [@theirs.id], Oauth::Grant.for_user(users(:two)).map(&:id)
  end

  private

    def grant(user, permissions)
      Oauth::Grant.create!(email_address: user.email_address, application: @client, permissions:,
                           resource: 'http://www.example.com/mcp')
    end
end
