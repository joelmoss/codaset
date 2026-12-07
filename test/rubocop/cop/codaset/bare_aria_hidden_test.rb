# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/bare_aria_hidden')

class RuboCop::Cop::Codaset::BareAriaHiddenTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  MSG = "Phlex renders `true` as a bare `aria-hidden`, which hides nothing; use `'true'`."

  def test_flags_and_corrects_aria_hidden_true_in_an_aria_hash
    assert_offense(<<~RUBY)
      s.path(d: 'M0 0', aria: { hidden: true })
                                        ^^^^ #{MSG}
    RUBY
    assert_correction(<<~RUBY)
      s.path(d: 'M0 0', aria: { hidden: 'true' })
    RUBY
  end

  def test_flags_and_corrects_an_aria_hidden_keyword
    assert_offense(<<~RUBY)
      li(role: 'separator', aria_hidden: true)
                                         ^^^^ #{MSG}
    RUBY
    assert_correction(<<~RUBY)
      li(role: 'separator', aria_hidden: 'true')
    RUBY
  end

  def test_leaves_the_html_hidden_attribute_and_spelled_values_alone
    assert_no_offenses(<<~RUBY)
      p(class: :@notice, hidden: true)
      span(aria: { hidden: 'true' }, data: { hidden: true })
    RUBY
  end

  private

    # The project's own Ruby, parsed as `bin/rubocop` parses it (TargetRubyVersion 4.0).
    def target_ruby_version = 4.0
    def parser_engine = :parser_prism

    def cop_class = RuboCop::Cop::Codaset::BareAriaHidden
end
