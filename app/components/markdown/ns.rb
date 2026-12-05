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
  # "Description" section rather than an h1 beside the card's title. Only real tags are matched:
  # a heading written in a code block, or as raw HTML, is escaped to `&lt;h1&gt;` by then.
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
    HEADING_TAG = %r{<(/?)h([1-6])\b}

    prop :source, String, :positional

    def view_template
      # rubocop:disable-next Rails/OutputSafety -- escaped by RENDERER's safe mode, see above
      div(class: :@base) { raw safe(html) }
    end

    private

      def html
        RENDERER.to_html(@source).gsub(HEADING_TAG) do
          "<#{Regexp.last_match(1)}h#{[Regexp.last_match(2).to_i + HEADING_LEVELS_DOWN, 6].min}"
        end
      end
  end
end
