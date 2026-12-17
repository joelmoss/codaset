# frozen_string_literal: true

class Views::Layouts::Base < Phlex::HTML
  include Proscenium::Phlex::IncludeAssets
  include Proscenium::Phlex::CssModules
  include Proscenium::Phlex::Sideload

  self.abstract_class = true

  # The browser chrome's tint, which a meta tag cannot take from a CSS variable: `--bg-0` of each
  # scheme in lib/themes/tokens.css, and `--forest` for a page that is Forest in both (the landing
  # page names it with `theme_colour`). Keep these in step with tokens.css.
  THEME_COLOURS = { 'light' => '#f3efe6', 'dark' => '#0c0e0d' }.freeze
  FOREST = '#0e5c48'

  include Phlexible::Rails::ControllerVariables
  include Phlex::Rails::Helpers::CSPMetaTag
  include Phlex::Rails::Helpers::CSRFMetaTags
  include Phlex::Rails::Helpers::StylesheetLinkTag

  extend Literal::Properties

  delegate :request, :controller, :params, to: :view_context

  prop :view, _Any, :positional

  # Helper method to get the CSP nonce for the current request. Rails automatically generates and
  # includes this in the CSP header.
  def csp_nonce
    @csp_nonce ||= view_context.content_security_policy_nonce
  end

  def view_template(&)
    doctype
    html(**html_attributes) do
      head
      body(&)
    end
  end

  # A view (or its controller) can force `data-theme` on `<html>` to override the OS-preferred
  # color scheme. No page does today.
  def html_attributes
    attrs = { lang: I18n.locale.to_s }
    attrs[:data] = { theme: } if theme
    attrs
  end

  def theme = @view.try(:theme) || controller.try(:theme)

  def page_title = view_context.breadcrumbs_for_title(primary: true).presence || 'Codaset'

  def head
    super do
      # Page title is first taken from the view if defined, then from the controller, then from the
      # layout.
      title { @view&.try(:page_title) || controller.try(:page_title) || page_title }

      link rel: 'preload', href: '/fonts/InterVariable.woff2', as: 'font', type: 'font/woff2',
           crossorigin: 'anonymous'
      link rel: 'preload', href: '/fonts/InterVariable-Italic.woff2', as: 'font',
           type: 'font/woff2', crossorigin: 'anonymous'

      # include_sentry

      yield if block_given?

      # A view's own script that must run before the first paint (e.g. applying a remembered
      # light/dark choice). Inline, so it carries the CSP nonce.
      if (js = @view.try(:head_script))
        script(nonce: csp_nonce) { safe(js) }
      end

      csp_meta_tag
      csrf_meta_tags

      # Who the viewer is, for the one thing the server cannot decide. The lock roster is broadcast
      # verbatim to everybody, so "which of these holds is mine" has to be answered on the client —
      # see app/components/sync/locks/ns.js. The id alone, never the address.
      meta name: 'current-user-id', content: Current.user.id if Current.user
      render Phlexible::Rails::MetaTagsComponent
      render_social_meta_tags

      # Tints the browser/OS chrome (Android address bar, iOS PWA status bar, Safari tab strip) to
      # match `--bg-0` from lib/themes/tokens.css. A forced theme skips the media queries so the
      # chrome tint doesn't fight the OS preference when the page itself doesn't, and a page of one
      # colour in both schemes names that colour.
      if (colour = @view.try(:theme_colour))
        meta name: 'theme-color', content: colour
      elsif theme
        meta name: 'theme-color', content: THEME_COLOURS.fetch(theme)
      else
        THEME_COLOURS.each do |scheme, tint|
          meta name: 'theme-color', content: tint, media: "(prefers-color-scheme: #{scheme})"
        end
      end

      # Icons are generated from public/images/mark.svg by `rake favicons` — see lib/tasks.
      # The explicit `sizes` on the ICO is what stops Chrome preferring it over the SVG.
      link rel: 'icon', href: '/favicon.ico', sizes: '32x32'
      link rel: 'icon', href: '/icon.svg', type: 'image/svg+xml'
      link rel: 'apple-touch-icon', href: '/apple-touch-icon.png'
      link rel: 'manifest', href: '/site.webmanifest'

      include_stylesheet('lib/common.css')
      include_assets
    end
  end

  # def body(**)
  #   super do
  #     # https://stackoverflow.com/questions/14389566/stop-css-transition-from-firing-on-page-load
  #     script(type: 'text/javascript', nonce: csp_nonce) { ' ' } if !request.sheet?

  #     yield if block_given?
  #   end
  # end

  private

    # Include the common styles for all pages. This is used to include styles that are shared across
    # multiple layouts. It also ensures critical styles are included first.
    def include_stylesheet(path)
      filepath = Rails.root.join(path).to_s
      filepath = Array(Proscenium::Resolver.resolve(filepath)).first
      stylesheet_link_tag(filepath.delete_prefix('/'), extname: false)
    end

    # Social metadata uses `property` for Open Graph and `name` for Twitter/X. The generic
    # controller meta-tag helper only emits `name`, so views can opt in to the richer structure
    # needed by social crawlers.
    def render_social_meta_tags
      @view&.try(:social_meta_tags)&.each do |attribute, tags|
        tags.each { |name, content| meta(**{ attribute => name, content: }) }
      end
    end
end
