# frozen_string_literal: true

require 'test_helper'

class WorkroomDocsTest < ActiveSupport::TestCase
  FIXTURE = Rails.root.join('test/support/workroom_docs')

  let(:site) { WorkroomDocs::Site.new(FIXTURE) }
  let(:first) { site.page('guides/first') }

  # The ids the workroom repo's check expects (internal/docsite/docsite_test.go, TestAnchor). A link
  # that passes that check must land on the same heading here.
  test 'heading anchors match the docs-site contract' do
    Dir.mktmpdir do |dir|
      root = Pathname(dir)
      root.join('pages/guides').mkpath
      root.join('nav.yml').write("- title: G\n  pages:\n    - title: A\n      page: guides/a\n")
      root.join('pages/guides/a.md').write(<<~MD)
        ---
        title: A
        description: A.
        ---

        ## Open a pull request
        ## The `workrooms_dir` key
        ## Run <kbd>⌘</kbd><kbd>R</kbd>
        ## See [the CLI](../cli/workroom.md)
        ## Approve scripts {nightly}
        ## Ports & forwarding: 3000/tcp
        ## Café über
      MD

      ids = Nokogiri::HTML5.fragment(WorkroomDocs::Site.new(root).page('guides/a').html)
                           .css('h2').pluck('id')

      assert_equal %w[open-a-pull-request the-workrooms_dir-key run-r see-the-cli approve-scripts
                      ports--forwarding-3000tcp café-über], ids
    end
  end

  test 'a repeated heading gets a numbered anchor' do
    ids = Nokogiri::HTML5.fragment(site.page('guides/second').html).css('h2').pluck('id')

    assert_equal %w[same same-1], ids
  end

  # The CSP refuses inline styles, so a `style` attribute anywhere would be dropped by the browser.
  test 'no page renders a style attribute' do
    site.names.each do |name|
      assert_empty Nokogiri::HTML5.fragment(site.page(name).html).css('[style]'), name
    end
  end

  test 'a heading marked nightly gets a badge, and the marker never reaches the page' do
    html = Nokogiri::HTML5.fragment(first.html)

    badge = html.at_css('h3#approve-scripts a.nightly-badge')

    assert_equal 'Nightly', badge&.at_css('span:first-child')&.text
    assert_equal WorkroomDocs::NIGHTLY_URL, badge['href']
    assert_equal WorkroomDocs::NIGHTLY_TIP, badge.at_css('.nightly-tip[role="tooltip"]')&.text
    assert_no_match(/\{nightly\}(?!<)/, html.css('h1, h2, h3, h4').map(&:text).join)
    assert_includes html.css('pre').last.text, '## Not a heading {nightly}'
  end

  test 'links between pages point at page URLs, keeping their anchor' do
    html = Nokogiri::HTML5.fragment(first.html)

    assert html.at_css('a[href="/workroom/docs/guides/second#same-1"]')
    assert html.at_css('a[href="https://example.com"]')
    assert_equal '/workroom/docs/guides/first',
                 Nokogiri::HTML5.fragment(site.page('index').html).at_css('a')['href']
  end

  test 'an image with a .dark twin renders both, one for each theme' do
    html = Nokogiri::HTML5.fragment(first.html)

    assert html.at_css('img.light-only[src="/workroom/docs/images/shot.png"]')
    assert html.at_css('img.dark-only[src="/workroom/docs/images/shot.dark.png"]')
    assert_nil html.at_css('img[src="/workroom/docs/images/plain.png"]')['class']
  end

  test 'code is highlighted with classes' do
    pre = Nokogiri::HTML5.fragment(first.html).at_css('pre.highlight')

    assert_equal 'sh', pre['lang']
    assert pre.at_css('span.nb')
  end

  test 'a line break in the source is not a line break on the page' do
    assert_empty Nokogiri::HTML5.fragment(first.html).css('br')
  end

  test 'alerts, kbd and tables render' do
    html = Nokogiri::HTML5.fragment(first.html)

    assert html.at_css('.markdown-alert-note')
    assert html.at_css('kbd')
    assert html.at_css('.table-scroll > table')
  end

  test 'the table of contents lists ## and ### headings' do
    assert_equal [{ id: 'open-a-pull-request', text: 'Open a pull request', level: 2 },
                  { id: 'approve-scripts', text: 'Approve scripts', level: 3 }], first.toc
  end

  test 'search sections land on their heading' do
    index = site.search_index

    assert_includes index, { url: '/workroom/docs/guides/first', page: 'First guide', heading: nil,
                             text: 'An intro paragraph about workrooms.' }
    assert(index.any? { it[:url] == '/workroom/docs/guides/first#approve-scripts' })
  end

  test 'the Markdown twin carries the title, description and Nightly notes' do
    markdown = site.page('guides/second').markdown

    assert markdown.start_with?("# Second guide\n\n> A Nightly page.\n\n")
    assert_includes markdown, 'only in Nightly builds'
    assert_includes first.markdown, '### Approve scripts (Nightly only)'
  end

  # The twins' URLs don't mirror the folders (`pages/index.md` is `/workroom/docs.md`), so a
  # relative link as written would miss.
  test 'the Markdown twin links to site paths, and leaves code blocks alone' do
    assert_includes site.page('index').markdown, '[first guide](/workroom/docs/guides/first.md)'

    markdown = first.markdown

    assert_includes markdown, '[the second guide](/workroom/docs/guides/second.md#same-1)'
    assert_includes markdown, '![A shot](/workroom/docs/images/shot.png)'
    assert_includes markdown, '[a site](https://example.com)'
    assert_includes markdown, "```text\n## Not a heading {nightly}\n```"
  end

  test 'llms.txt lists every page with its Markdown URL' do
    txt = site.llms_txt('https://codaset.dev')

    assert_includes txt, '- [First guide](https://codaset.dev/workroom/docs/guides/first.md): ' \
                         'Every rule of the docs-site contract, once.'
    assert_includes txt, '[Fixture docs](https://codaset.dev/workroom/docs.md)'
  end

  test 'previous and next follow the nav' do
    assert_equal 'guides/first', site.next_entry('index')[:page]
    assert_equal 'guides/second', site.next_entry('guides/first')[:page]
    assert_nil site.previous_entry('index')
    assert_nil site.next_entry('guides/second')
  end

  test 'only pages in the nav, and images in the folder, can be reached' do
    assert_raises(WorkroomDocs::NotFound) { site.page('guides/missing') }
    assert_raises(WorkroomDocs::NotFound) { site.page('../nav') }
    assert_raises(WorkroomDocs::NotFound) { site.image('../nav.yml') }
    assert_equal FIXTURE.join('images/shot.png').to_s, site.image('shot.png')
  end

  test 'only image files are served as images, never a symlink' do
    Dir.mktmpdir do |dir|
      root = Pathname(dir)
      root.join('images').mkpath
      root.join('nav.yml').write("[]\n")
      %w[shot.png Photo.JPG page.html icon.svg].each { root.join('images', it).write('x') }
      File.symlink(root.join('nav.yml'), root.join('images/leak.png'))

      assert_equal %w[Photo.JPG shot.png], WorkroomDocs::Site.new(root).image_names.sort
    end
  end

  test 'a folder without docs is unavailable' do
    assert_raises(WorkroomDocs::Unavailable) { WorkroomDocs::Site.new(Rails.root.join('tmp/nope')) }
  end

  # Renders the real docs (the workroom repo's docs-site/) when WORKROOM_DOCS_PATH names them: CI's
  # repository_dispatch run sets it, so docs Codaset can't render never deploy.
  test 'every real docs page renders' do
    path = ENV.fetch('WORKROOM_DOCS_PATH', nil).to_s
    skip 'WORKROOM_DOCS_PATH names no docs' if !File.file?(File.join(path, 'nav.yml'))

    real = WorkroomDocs::Site.new(path)
    real.names.each do |name|
      page = real.page(name)

      assert_predicate page.html, :present?, name
      assert_empty Nokogiri::HTML5.fragment(page.html).css('[style]'), name
    end
    assert_predicate real.search_index, :any?
  end
end
