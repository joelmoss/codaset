# frozen_string_literal: true

require 'test_helper'
require 'crass'
require 'loofah'

class ThemeTokensTest < ActiveSupport::TestCase
  COLOUR_FUNCTIONS = %w[rgb rgba hsl hsla hwb lab lch oklab oklch color].freeze
  NAMED_COLOURS = (Loofah::HTML5::SafeList::ACCEPTABLE_CSS_COLORS |
                   Loofah::HTML5::SafeList::ACCEPTABLE_CSS_EXTENDED_COLORS |
                   %w[rebeccapurple]).freeze
  HEX = /#(?:\h{3,4}|\h{6}|\h{8})\b/

  test 'stylesheet colours come from theme tokens' do
    tokens = Rails.root.join('lib/themes/tokens.css')
    paths = Rails.root.glob('{app,lib/themes}/**/*.css') - [tokens]
    offenders = paths.flat_map do |path|
      literals(path.read).map { "#{path.relative_path_from(Rails.root)}: #{it}" }
    end

    assert_empty offenders, 'Use a variable from lib/themes/tokens.css'
  end

  test 'static pages, mail, theme metadata and favicon colours stay in the palette' do
    tokens = Rails.root.join('lib/themes/tokens.css').read.gsub(%r{/\*.*?\*/}m, '')
    palette = tokens.scan(HEX).map(&:downcase)
    copies = %w[public/*.html public/images/mark-on-forest.svg lib/tasks/favicons.rake
                app/views/layouts/base.rb app/views/layouts/mailer.* app/views/*_mailer/*.erb]
    copies.flat_map { Rails.root.glob(it) }.each do |path|
      assert_empty path.read.scan(HEX).map(&:downcase) - palette,
                   path.relative_path_from(Rails.root)
    end

    backgrounds = tokens[/--bg-0:\s*light-dark\(([^)]+)\)/, 1].scan(HEX)
    assert_equal backgrounds, Views::Layouts::Base::THEME_COLOURS.values_at('light', 'dark')
    assert_equal tokens[/--forest:\s*(#\h+);/, 1], Views::Layouts::Base::FOREST
    manifest = JSON.parse(Rails.public_path.join('site.webmanifest').read)
    assert_equal [Views::Layouts::Base::FOREST] * 2, manifest.values_at('theme_color',
                                                                        'background_color')
    mark = Rails.public_path.join('images/mark.svg').read
    assert_equal mark, Rails.public_path.join('icon.svg').read
    assert_equal %w[forest mint].map { tokens[/--#{it}:\s*(#\h+);/, 1] },
                 mark.scan(/\.p\{fill:(#\h+)/).flatten
  end

  test 'distinguishes nested declarations from selectors, strings, URLs and comments' do
    css = <<~CSS
      #abc.red { content: "#fff"; background: url(#abc); /* rgb(0 0 0) */
        background: linear-gradient(Red, rebeccapurple);
        &:hover { color: var(--ink, #abcd); box-shadow: 0 1px RGBA(0,0,0,.2) }
      }
    CSS
    assert_equal ['Red', 'rebeccapurple', '#abcd', 'RGBA('], literals(css)
  end

  private

    def literals(css)
      statements = Crass::Tokenizer.tokenize(css).slice_after { %i[semicolon { }].include?(it[:node]) }
      statements.reject { it.last[:node] == :'{' }.flatten.filter_map { it[:raw] if colour?(it) }
    end

    def colour?(token)
      case token
      in { node: :hash, value: } then value.match?(/\A(?:\h{3,4}|\h{6}|\h{8})\z/)
      in { node: :function, value: } then COLOUR_FUNCTIONS.include?(value.downcase)
      in { node: :ident, value: } then NAMED_COLOURS.include?(value.downcase)
      else false
      end
    end
end
