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
  HEX_LITERAL = /\A#{HEX}\z/
  TOKENS = Rails.root.join('lib/themes/tokens.css')

  test 'stylesheet colours come from theme tokens' do
    paths = Rails.root.glob('{app,lib/themes}/**/*.css') - [TOKENS]
    offenders = paths.flat_map do |path|
      literals(path.read).map { "#{path.relative_path_from(Rails.root)}: #{it}" }
    end

    assert_empty offenders, 'Use a variable from lib/themes/tokens.css'
  end

  test 'static error pages use the corresponding light and dark tokens' do
    colours = { 'bg' => token('bg-0'), 'text-1' => token('text-1'), 'text-2' => token('text-2'),
                'accent' => token('accent') }
    schemes = %w[light dark]
    Rails.public_path.glob('*.html').each do |path|
      page = Nokogiri::HTML5(path.read)
      css = page.css('style, [style]').map { it['style'] || it.text }.join(";\n")
      colours.each do |name, pair|
        values = css.scan(/--#{name}:\s*([^;]+);/).flatten
        assert_equal pair, values, "#{path.basename}: --#{name}"
      end
      assert_empty literals(css) - colours.values.flatten, path.to_s
      schemes.each_with_index do |scheme, index|
        meta = page.at_css("meta[name='theme-color'][media='(prefers-color-scheme: #{scheme})']")
        assert_equal colours.fetch('bg')[index], meta&.[]('content'), path.to_s
      end
    end
  end

  test 'mail uses light theme colours for each inline property' do
    allowed = {
      'background' => %w[bg-0 bg-2], 'border' => %w[bg-4],
      'color' => %w[text-1 text-2 forest cream], 'bgcolor' => %w[forest]
    }.transform_values { |names| names.map { token(it).first } }
    Rails.root.glob('app/views/{layouts/mailer,*_mailer/*}.html.erb').each do |path|
      # Include ERB helper options (style: '…') as well as literal HTML attributes.
      path.read.scan(/\b(style|bgcolor)(?:=|:\s*)(["'])(.*?)\2/m) do |name, _, value|
        css = name == 'bgcolor' ? "bgcolor: #{value}" : value
        Crass.parse_properties(css).each do |property|
          next if property[:node] != :property

          colours = literals(property[:value])
          next if colours.empty?

          assert_empty colours - allowed.fetch(property[:name], []),
                       "#{path.basename}: #{property[:name]}"
        end
      end
    end
  end

  test 'theme metadata matches the page background and Forest' do
    assert_equal token('bg-0'), Views::Layouts::Base::THEME_COLOURS.values_at('light', 'dark')
    assert_equal token('forest').first, Views::Layouts::Base::FOREST
    manifest = JSON.parse(Rails.public_path.join('site.webmanifest').read)
    assert_equal token('forest') * 2, manifest.values_at('theme_color', 'background_color')
  end

  test 'the mark and generated icons match the shared brand colours' do
    mark = Rails.public_path.join('images/mark.svg').read
    assert_equal mark, Rails.public_path.join('icon.svg').read
    assert_equal token('accent'), mark.scan(/\.p\{fill:(#\h+)/).flatten
    assert_equal token('accent-2').first, mark[/\.s\{fill:(#\h+)/, 1]

    task = Rails.root.join('lib/tasks/favicons.rake').read
    assert_equal token('forest').first, task[/FOREST = '(#\h+)'/, 1]
    tile = Rails.public_path.join('images/mark-on-forest.svg').read
    { p: 'cream', s: 'mist', t: 'fern' }.each do |layer, name|
      assert_equal token(name).first, task[/#{layer}: '(#\h+)'/, 1]
      assert_equal token(name).first, tile[/\.#{layer}\{fill:(#\h+)/, 1]
    end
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

    # A single brand colour or the light/dark pair, resolving aliases such as --accent.
    def token(name)
      @tokens ||= TOKENS.read.gsub(%r{/\*.*?\*/}m, '').scan(/--([\w-]+):\s*([^;]+);/).to_h
      value = @tokens.fetch(name).gsub(/var\(--([\w-]+)\)/) { @tokens.fetch(Regexp.last_match(1)) }
      value.scan(HEX)
    end

    def literals(css)
      statements = Crass::Tokenizer.tokenize(css).slice_after { %i[semicolon { }].include?(it[:node]) }
      statements.reject { it.last[:node] == :'{' }.flatten.filter_map { it[:raw] if colour?(it) }
    end

    def colour?(token)
      case token
      in { node: :hash, raw: } then raw.match?(HEX_LITERAL)
      in { node: :function, value: } then COLOUR_FUNCTIONS.include?(value.downcase)
      in { node: :ident, value: } then NAMED_COLOURS.include?(value.downcase)
      else false
      end
    end
end
