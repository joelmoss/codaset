# frozen_string_literal: true

require 'test_helper'

# Opt-in: proves the broker's GitHub assumptions against a real test App (eng R17, R29, R33, Q7).
# Skipped unless these are set (see docs/workroom-broker-runbook.md, "Live test"):
#
#   GITHUB_APP_LIVE_APP_ID, GITHUB_APP_LIVE_CLIENT_ID, GITHUB_APP_LIVE_PRIVATE_KEY_PATH
#   GITHUB_APP_LIVE_INSTALLATION_ID       an installation on selected repositories
#   GITHUB_APP_LIVE_REPO_A, _REPO_A_ID    a throwaway repository the installation covers
#   GITHUB_APP_LIVE_REPO_B, _REPO_B_ID    a second covered repository
#   GITHUB_APP_LIVE_UNSELECTED_REPO_ID    a repository in the same account the install excludes
#   GITHUB_APP_LIVE_WRITER_TOKEN          an App user token for someone who can push to A
#   GITHUB_APP_LIVE_READER_TOKEN          an App user token for someone who can only read A
#
# It creates and deletes a branch and a workflow file in repository A.
class GithubAppLiveTest < ActiveSupport::TestCase
  ENV_PREFIX = 'GITHUB_APP_LIVE_'

  setup do
    skip 'set GITHUB_APP_LIVE_* to run the live GitHub test' if ENV["#{ENV_PREFIX}APP_ID"].blank?

    WebMock.allow_net_connect!
    @original_app = Rails.configuration.x.github_app
    Rails.configuration.x.github_app = @original_app.merge(
      app_id: live(:app_id), client_id: live(:client_id),
      private_key: File.read(live(:private_key_path))
    )
  end

  teardown do
    Rails.configuration.x.github_app = @original_app if @original_app
    WebMock.disable_net_connect!(allow_localhost: true)
  end

  test 'a minted token writes to its one repository and not to another' do
    token = GithubApp.installation_token(installation, repo_a_id).token

    assert_equal 201, create_branch(live(:repo_a), token).status
    assert_includes [403, 404], create_branch(live(:repo_b), token).status
  ensure
    delete_branch(live(:repo_a), token) if token
  end

  test 'a read-only token cannot write' do
    token = GithubApp.installation_token(installation, repo_a_id,
                                         permissions: { contents: 'read' }).token

    assert_includes [403, 404], create_branch(live(:repo_a), token).status
  end

  test 'contents and workflows write can change a workflow file' do
    token = GithubApp.installation_token(installation, repo_a_id).token
    path = ".github/workflows/broker-live-#{SecureRandom.hex(4)}.yml"
    body = { message: 'Broker live test', content: Base64.strict_encode64("on: push\njobs: {}\n") }
    created = api(:put, "repos/#{live(:repo_a)}/contents/#{path}", token, body)

    assert_equal 201, created.status
  ensure
    if created&.status == 201
      sha = JSON.parse(created.body).dig('content', 'sha')
      api(:delete, "repos/#{live(:repo_a)}/contents/#{path}", token,
          { message: 'Remove broker live test file', sha: })
    end
  end

  test 'a revoked token stops working, and revoking it again answers 401' do
    token = GithubApp.installation_token(installation, repo_a_id).token

    assert GithubApp.revoke_installation_token(token)
    assert_equal 401, api(:get, "repositories/#{repo_a_id}", token).status
    assert_equal 401, api(:delete, 'installation/token', token).status
  end

  test 'coverage uses the repository-access 422 for an excluded repository' do
    assert_equal :covered, GithubApp.coverage(installation, repo_a_id)
    assert_equal :not_covered, GithubApp.coverage(installation, live(:unselected_repo_id).to_i)
  end

  test "the push check reads the user's role" do
    assert GithubApp.user_repository(live(:writer_token), repo_a_id)[:push]
    assert_not GithubApp.user_repository(live(:reader_token), repo_a_id)[:push]
  end

  private

    def live(name) = ENV.fetch("#{ENV_PREFIX}#{name.to_s.upcase}")

    def installation = live(:installation_id).to_i

    def repo_a_id = live(:repo_a_id).to_i

    def api(verb, path, token, body = nil)
      Faraday.new(url: 'https://api.github.com').run_request(
        verb, path, body&.to_json,
        'Authorization' => "token #{token}", 'Accept' => 'application/vnd.github+json'
      )
    end

    # When the token can't see the repository, its refusal is the answer: posting a nil sha would
    # come back as a 422 from body validation, which says nothing about the token's scope.
    def create_branch(repo, token)
      head = api(:get, "repos/#{repo}/commits/HEAD", token)
      return head if head.status != 200

      api(:post, "repos/#{repo}/git/refs", token,
          { ref: "refs/heads/broker-live-#{Process.pid}", sha: JSON.parse(head.body)['sha'] })
    end

    def delete_branch(repo, token)
      api(:delete, "repos/#{repo}/git/refs/heads/broker-live-#{Process.pid}", token)
    end
end
