# frozen_string_literal: true

# The Workroom documentation at /workroom/docs. The pages are Markdown kept in the workroom repo's
# `site/docs/` (`docs-site/` before the site moved), whose README.md is the format contract this
# implements, and which the workroom
# repo's own check (`internal/docsite`) enforces before a page can merge. The plan and its
# decisions are in that repo's `docs/designs/docs-site.md`.
#
# Where the pages come from:
#
# - `WORKROOM_DOCS_PATH`, when set (`make docs-preview` in the workroom repo, CI, tests).
# - In development, a workroom checkout next to this one: `../workroom/site/docs`.
# - Otherwise `vendor/workroom-docs/site/docs`, which the deploy fetches
#   (`bin/fetch-workroom-docs`).
#
# Development reads the files on every request, so an edit shows on the next load. Elsewhere the
# docs can't change without a deploy, so each root's `Site`, and every page it renders, is kept for
# the life of the process.
module WorkroomDocs
  BASE_PATH = '/workroom/docs'
  EDIT_URL = 'https://github.com/joelmoss/workroom/edit/master/site/docs/pages'

  # Where a Nightly badge leads, and what its tooltip says. The `nightly` tag is a rolling
  # release that each Nightly build replaces, so the link is always to the newest one.
  NIGHTLY_URL = "#{WorkroomRelease::REPO_URL}/releases/tag/nightly".freeze
  NIGHTLY_TIP = 'Only in Nightly builds so far: the newest features, before they reach a release.'

  # A page, image or file the docs don't have.
  class NotFound < StandardError; end

  # The docs folder itself is missing: a deploy that didn't fetch them, or a development machine
  # without a workroom checkout beside this one.
  class Unavailable < StandardError; end

  # The docs live in the workroom repo's `site/docs`, which was `docs-site` before the site moved
  # there: read the new folder when it exists, else the old one.
  def self.default_root(base)
    new_root = base.join('site/docs')
    old_root = base.join('docs-site')
    new_root.directory? || !old_root.directory? ? new_root : old_root
  end

  def self.root
    base = Rails.root.join(Rails.env.development? ? '../workroom' : 'vendor/workroom-docs')
    Pathname(ENV.fetch('WORKROOM_DOCS_PATH') { default_root(base) }).expand_path
  end

  def self.site
    return Site.new(root) if Rails.env.development?

    @sites ||= {}
    @sites[root] ||= Site.new(root)
  end

  # The URL of a page, from its name: its path under `pages/` without `.md`.
  def self.url(name) = name == 'index' ? BASE_PATH : "#{BASE_PATH}/#{name}"
end
