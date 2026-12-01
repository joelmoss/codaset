# frozen_string_literal: true

require 'test_helper'

# Workroom lives at workroom.computer (workroom#854). Every old Workroom URL on codaset.dev and
# codaset.app redirects there permanently, in one hop and to the mapped path, so codaset.dev never
# goes through codaset.app first.
class CodasetDevRedirectTest < ActionDispatch::IntegrationTest
  HOSTS = %w[codaset.dev codaset.app].freeze

  MAP = {
    '/workroom' => 'https://workroom.computer/',
    '/workroom/' => 'https://workroom.computer/',
    '/workroom/download' => 'https://workroom.computer/download',
    '/workroom/docs' => 'https://workroom.computer/docs',
    '/workroom/docs.md' => 'https://workroom.computer/docs.md',
    '/workroom/docs/guides/first' => 'https://workroom.computer/docs/guides/first',
    '/workroom/docs/guides/first.md' => 'https://workroom.computer/docs/guides/first.md',
    '/workroom/docs/llms.txt' => 'https://workroom.computer/docs/llms.txt',
    '/workroom/docs/search.json' => 'https://workroom.computer/docs/search.json',
    '/workroom/docs/images/a.png' => 'https://workroom.computer/docs/images/a.png'
  }.freeze

  HOSTS.each do |host|
    MAP.each do |path, target|
      test "GET #{host}#{path} is a single permanent hop to #{target}" do
        host! host
        get path

        assert_response :moved_permanently
        assert_equal target, response.location
      end
    end

    test "#{host} keeps the query string" do
      host! host
      get '/workroom/docs/guides/first?x=1&y=2'

      assert_equal 'https://workroom.computer/docs/guides/first?x=1&y=2', response.location
    end

    test "HEAD #{host}/workroom/download is a 301" do
      host! host
      head '/workroom/download'

      assert_response :moved_permanently
      assert_equal 'https://workroom.computer/download', response.location
    end

    test "POST #{host}/workroom/docs is a 308, which keeps the method" do
      host! host
      post '/workroom/docs'

      assert_response :permanent_redirect
      assert_equal 'https://workroom.computer/docs', response.location
    end
  end

  test 'a path that only starts with workroom is not redirected' do
    host! 'codaset.dev'
    get '/workrooms'

    assert_response :not_found
  end
end
