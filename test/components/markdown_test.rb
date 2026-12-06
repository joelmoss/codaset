# frozen_string_literal: true

require 'test_helper'
require_relative '../test_helpers/phlex_render_test_helper'

# Markdown itself is Commonmarker's to test. What is ours is the options it is built with: the
# GitHub extensions are on, and nothing a writer puts in the text can run in a reader's browser.
class Components::MarkdownTest < ActiveSupport::TestCase
  include PhlexRenderTestHelper

  test 'renders the GitHub extensions, a table among them' do
    html = render_module(Components::Markdown.new("| a | b |\n|---|---|\n| 1 | 2 |"))

    assert_equal %w[1 2], html.css('table tbody td').map(&:text)
  end

  test 'a single newline is a line break, as GitHub renders issues' do
    html = render_module(Components::Markdown.new("one\ntwo"))

    assert_equal 1, html.css('p br').size
  end

  test 'headings sit two levels down, under the page section they render in' do
    source = "# One\n\n## Two\n\n##### Five\n\n```\n<h1>\n```"
    html = render_module(Components::Markdown.new(source))

    assert_equal %w[h3 h4 h6], html.css('h1, h2, h3, h4, h5, h6').map(&:name)
    assert_equal "<h1>\n", html.at_css('pre').text
  end

  test 'an image is a link to it, never loaded' do
    html = render_module(Components::Markdown.new('![a diagram](https://x.test/d.png) ![](https://x.test/e.png)'))

    assert_empty html.css('img')
    assert_equal([['https://x.test/d.png', 'a diagram'], ['https://x.test/e.png', 'https://x.test/e.png']],
                 html.css('a').map { [it['href'], it.text] })
  end

  test 'escapes raw HTML and drops script links, so nothing written in the text runs' do
    html = render_module(Components::Markdown.new(<<~MARKDOWN))
      <script>alert(1)</script>

      [click](javascript:alert(1))
    MARKDOWN

    assert_empty html.css('script')
    assert_includes html.text, '<script>alert(1)</script>'
    assert_equal [''], html.css('a').pluck('href')
  end
end
