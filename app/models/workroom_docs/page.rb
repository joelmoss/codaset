# frozen_string_literal: true

module WorkroomDocs
  # One Markdown page, rendered as the workroom repo's docs-site/README.md says: front matter for
  # the title, GitHub-flavoured Markdown with alerts and `<kbd>`, a ` {nightly}` marker at the end
  # of a heading, relative `.md` links between pages, and images with an optional `.dark` twin.
  #
  # The HTML carries no `style` attribute anywhere: the CSP refuses inline styles. That is why code
  # is highlighted by rouge into classes (styled in the docs layout's CSS) and commonmarker's own
  # highlighter, which writes colours inline, is switched off.
  class Page
    FRONT_MATTER_KEYS = %w[title description nightly].freeze
    NIGHTLY = ' {nightly}'
    FENCE = /\A {0,3}(```|~~~)/
    ATX_HEADING = /\A {0,3}\#{1,6}\s/
    LINK = /(!?)\[([^\]]*)\]\(([^)\s]+)((?:\s+"[^"]*")?)\)/

    OPTIONS = {
      parse: { smart: false },
      # `<kbd>` is the one raw HTML the contract allows. Commonmarker 2 makes every line break a
      # <br> unless told not to; the pages wrap their source lines.
      render: { unsafe: true, hardbreaks: false },
      extension: { header_ids: '', alerts: true, table: true, strikethrough: true, autolink: true,
                   tasklist: true }
    }.freeze

    attr_reader :site, :name, :title, :description, :body

    def initialize(site, name)
      @site = site
      @name = name
      path = site.root.join('pages', "#{name}.md")
      raise NotFound, "no docs page file #{path}" if !path.file?

      front_matter, @body = split(path.read)
      @title = front_matter.fetch('title')
      @description = front_matter.fetch('description')
      @nightly = front_matter['nightly'] == true
    end

    def nightly? = @nightly
    def url = WorkroomDocs.url(name)
    def edit_url = "#{EDIT_URL}/#{name}.md"
    def last_updated = @last_updated ||= site.last_updated(name)

    def html = rendered[:html]

    # The "On this page" list: every `##` and `###` heading, as [{ id:, text:, level: }].
    def toc = rendered[:toc]

    # The page split at each `##` to `####` heading, for search: [{ heading:, anchor:, text: }]. The
    # text before the first heading has no heading or anchor.
    def sections = rendered[:sections]

    # The page as Markdown, for `.md` URLs and llms.txt: its title as a heading, its description,
    # then its body with Nightly markers written out. A relative link becomes the site path of what
    # it points at, another page's Markdown twin or an image, since the served URLs don't mirror the
    # folders (`pages/index.md` is `/workroom/docs.md`). Code blocks are left as they are.
    def markdown
      body = map_prose_lines(@body) do |line|
        if ATX_HEADING.match?(line) && line.chomp.end_with?(NIGHTLY)
          line = "#{line.chomp.delete_suffix(NIGHTLY)} (Nightly only)\n"
        end
        line.gsub(LINK) do
          bang, text, href, title = Regexp.last_match.captures
          "#{bang}[#{text}](#{markdown_href(href)}#{title})"
        end
      end
      note = nightly? ? "This page describes a feature only in Nightly builds.\n\n" : ''
      "# #{title}\n\n> #{description}\n\n#{note}#{body.strip}\n"
    end

    private

      def split(source)
        source = source.gsub("\r\n", "\n")
        rest = source.delete_prefix("---\n")
        front, body = rest.split("\n---\n", 2)
        raise NotFound, "docs page #{name} has no front matter" if rest == source || body.nil?

        front_matter = YAML.safe_load(front)
        if !front_matter.is_a?(Hash) || (front_matter.keys - FRONT_MATTER_KEYS).any?
          raise NotFound, "docs page #{name} has unknown front matter"
        end

        [front_matter, body]
      end

      def rendered = @rendered ||= render

      def render
        markdown, nightly = strip_nightly_markers(@body)
        html = Commonmarker.to_html(markdown, options: OPTIONS,
                                              plugins: { syntax_highlighter: nil })
        doc = Nokogiri::HTML5.fragment(html)

        headings = doc.css('h1, h2, h3, h4, h5, h6')
        toc = headings.select { %w[h2 h3].include?(it.name) }.map do |heading|
          { id: heading['id'], text: heading.text.strip,
            level: heading.name.delete_prefix('h').to_i }
        end
        sections = split_sections(doc)

        headings.zip(nightly).each { |heading, flag| badge(heading) if flag }
        doc.css('pre[lang]').each { highlight(it) }
        doc.css('a[href]').each { rewrite_link(it) }
        doc.css('img[src]').each { rewrite_image(it) }
        doc.css('table').each { it.wrap('<div class="table-scroll"></div>') }

        { html: doc.to_html, toc:, sections: }
      end

      # Removes each heading's ` {nightly}` marker before parsing, so it never reaches the anchor,
      # and returns which headings had one, in document order.
      def strip_nightly_markers(markdown)
        flags = []
        text = map_prose_lines(markdown) do |line|
          next line if !ATX_HEADING.match?(line)

          flagged = line.chomp.end_with?(NIGHTLY)
          flags << flagged
          flagged ? "#{line.chomp.delete_suffix(NIGHTLY)}\n" : line
        end
        [text, flags]
      end

      # The Markdown with each line outside a fenced code block replaced by the block's result.
      def map_prose_lines(markdown)
        fence = nil
        markdown.lines.map do |line|
          if (match = FENCE.match(line))
            # A fence opens a code block and only the same fence closes it.
            if fence.nil? then fence = match[1]
            elsif fence == match[1] then fence = nil
            end
            next line
          end
          fence ? line : yield(line)
        end.join
      end

      # A link's destination in the Markdown twin: the site path of the page or image it points
      # at, or the link as written when it points anywhere else.
      def markdown_href(href)
        kind, name, anchor = target(href)
        case kind
        when :page then "#{WorkroomDocs.url(name)}.md#{"##{anchor}" if anchor}"
        when :image then "#{BASE_PATH}/images/#{name}"
        else href
        end
      end

      def split_sections(doc)
        sections = [{ heading: nil, anchor: nil, text: +'' }]
        doc.children.each do |node|
          if %w[h2 h3 h4].include?(node.name)
            sections << { heading: node.text.strip, anchor: node['id'], text: +'' }
          else
            sections.last[:text] << ' ' << node.text
          end
        end
        sections.each { it[:text] = it[:text].squish }
        sections.reject { it[:heading].nil? && it[:text].empty? }
      end

      # Added after the table of contents and sections are read, so neither picks up its text.
      def badge(heading)
        link = Nokogiri::XML::Node.new('a', heading.document)
        link['class'] = 'nightly-badge'
        link['href'] = NIGHTLY_URL
        link.add_child(heading.document.create_element('span', 'Nightly'))
        link.add_child(heading.document.create_element('span', NIGHTLY_TIP, class: 'nightly-tip',
                                                                            role: 'tooltip'))
        anchor = heading.at_css('a.anchor')
        anchor ? anchor.add_previous_sibling(link) : heading.add_child(link)
      end

      def highlight(pre)
        code = pre.at_css('code') || return
        lexer = Rouge::Lexer.find_fancy(pre['lang']) || Rouge::Lexers::PlainText
        code.inner_html = Rouge::Formatters::HTML.new.format(lexer.lex(code.text))
        pre['class'] = 'highlight'
      end

      def rewrite_link(link)
        kind, name, anchor = target(link['href'])
        return if kind != :page

        link['href'] = WorkroomDocs.url(name)
        link['href'] += "##{anchor}" if anchor
      end

      def rewrite_image(img)
        kind, path = target(img['src'])
        return if kind != :image

        img['src'] = "#{BASE_PATH}/images/#{path}"
        img['loading'] = 'lazy'
        dark = path.sub(/(\.[^.]+)\z/, '.dark\1')
        return if !site.image?(dark)

        # Two images rather than <picture>: <picture> follows only the OS setting, and the docs'
        # own light/dark choice must win over it. The stylesheet shows one of the pair.
        img['class'] = 'light-only'
        dark_img = img.dup
        dark_img['src'] = "#{BASE_PATH}/images/#{dark}"
        dark_img['class'] = 'dark-only'
        img.add_next_sibling(dark_img)
      end

      # What a relative link or image path in this page points at: [:page, name, anchor] or
      # [:image, path under images/], or nil for anything else (a URL, an anchor on this page, a
      # path outside the docs folder).
      def target(href)
        return if href.start_with?('#', '/') || href.match?(/\A[a-z][a-z0-9+.-]*:/i)

        file, anchor = href.split('#', 2)
        path = resolve(file) || return
        if path.start_with?('pages/') && path.end_with?('.md')
          [:page, path.delete_prefix('pages/').delete_suffix('.md'), anchor.presence]
        elsif path.start_with?('images/')
          [:image, path.delete_prefix('images/')]
        end
      end

      # A relative path from this page's file, as a path inside the docs folder, or nil when it
      # leaves the folder.
      def resolve(relative)
        joined = Pathname("pages/#{name}.md").dirname.join(relative).cleanpath.to_s
        joined if !joined.start_with?('..')
      end
  end
end
