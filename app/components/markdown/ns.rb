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
  # One converter, shared: Commonmarker checks the options when it is built, and an instance holds
  # no state, so a constant is safe across threads.
  class Markdown < Application
    RENDERER = Commonmarker.new(options: {
                                  extension: { strikethrough: true, table: true, autolink: true,
                                               tasklist: true },
                                  render: { unsafe: false, escape: true, github_pre_lang: true,
                                            gfm_quirks: true }
                                })

    prop :source, String, :positional

    def view_template
      # rubocop:disable-next Rails/OutputSafety -- escaped by RENDERER's safe mode, see above
      div(class: :@base) { raw safe(RENDERER.to_html(@source)) }
    end
  end
end
