# frozen_string_literal: true

module Components
  # Renders text a person wrote as GitHub-flavoured markdown: tables, task lists, strikethrough and
  # bare URLs as links, on top of CommonMark.
  #
  # The text is anybody's in the organisation, so the HTML it renders must not carry anything of
  # theirs that runs. Commonmarker's own safe mode does that and is left on (`unsafe: false`): a
  # `javascript:` or `data:` link loses its href, and raw HTML is escaped (`escape: true`) rather
  # than dropped, so a `<details>` pasted from GitHub reads as the text it was instead of silently
  # vanishing. That is what makes the `safe` below safe; never turn either option over.
  #
  # A single newline is a line break (`hardbreaks`), as GitHub renders issues and comments: the
  # text is typed into a textarea, where a new line means one, and much of it comes from GitHub.
  #
  # Its headings sit two levels down, so a "# Context" is an h3 inside the card page's h2
  # "Description" section rather than an h1 beside the card's title. Shifted on the parsed
  # document, so only markdown's own headings move, never text that merely looks like one.
  #
  # An image is rendered as a link to it, never loaded: loading it would tell whoever serves it
  # who opened the card, and when. The link reads as the image's alt text, else its address.
  #
  # One converter, shared: Commonmarker checks the options when it is built, and an instance holds
  # no state, so a constant is safe across threads.
  class Markdown < Application
    RENDERER = Commonmarker.new(options: {
                                  extension: { strikethrough: true, table: true, autolink: true,
                                               tasklist: true },
                                  render: { unsafe: false, escape: true, hardbreaks: true,
                                            github_pre_lang: true, gfm_quirks: true }
                                })

    HEADING_LEVELS_DOWN = 2

    prop :source, String, :positional

    def view_template
      # rubocop:disable-next Rails/OutputSafety -- escaped by RENDERER's safe mode, see above
      div(class: :@base) { raw safe(html) }
    end

    private

      def html
        document = RENDERER.parse(@source)
        nodes = []
        document.walk { nodes << it }
        nodes.each do |node|
          case node.type
          when :heading then node.header_level = [node.header_level + HEADING_LEVELS_DOWN, 6].min
          when :image then link_in_place_of(node)
          end
        end
        RENDERER.to_html(document)
      end

      def link_in_place_of(image)
        link = Commonmarker::Node.new(:link, url: image.url, title: image.title)
        alt = image.each.to_a
        alt.each { link.append_child(it) }
        link.append_child(Commonmarker::Node.new(:text, content: image.url)) if alt.empty?
        image.insert_before(link)
        image.delete
      end
  end
end
