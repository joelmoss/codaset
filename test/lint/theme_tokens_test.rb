# frozen_string_literal: true

require 'test_helper'
require 'crass'

class ThemeTokensTest < ActiveSupport::TestCase
  COLOUR_FUNCTIONS = %w[rgb rgba hsl hsla hwb lab lch oklab oklch color].freeze

  test 'stylesheet colours come from theme tokens' do
    tokens = Rails.root.join('lib/themes/tokens.css')
    paths = Rails.root.glob('{app,lib/themes}/**/*.css') - [tokens]
    offenders = paths.flat_map do |path|
      literals(path.read).map { "#{path.relative_path_from(Rails.root)}: #{it}" }
    end

    assert_empty offenders, 'Use a variable from lib/themes/tokens.css'
  end

  test 'distinguishes nested declarations from selectors, strings, URLs and comments' do
    css = <<~CSS
      #abc { content: "#fff"; background: url(#abc); /* rgb(0 0 0) */
        &:hover { color: var(--ink, #abcd); box-shadow: 0 1px RGBA(0,0,0,.2) }
      }
    CSS
    assert_equal ['#abcd', 'RGBA('], literals(css)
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
      else false
      end
    end
end
