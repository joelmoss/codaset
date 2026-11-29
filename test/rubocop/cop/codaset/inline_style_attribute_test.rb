# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/inline_style_attribute')

class RuboCop::Cop::Codaset::InlineStyleAttributeTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  def test_flags_a_style_attribute_on_an_element
    assert_offense(<<~RUBY)
      div(class: :@card, style: 'display: none') { title }
                         ^^^^^^^^^^^^^^^^^^^^^^ The content security policy refuses inline styles; use a CSS module class instead.
    RUBY
    assert_no_corrections
  end

  def test_flags_a_computed_style_on_a_void_element
    assert_offense(<<~RUBY)
      img(src:, style: { width: "\#{size}px" })
                ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ The content security policy refuses inline styles; use a CSS module class instead.
    RUBY
  end

  def test_leaves_elements_without_style_alone
    assert_no_offenses(<<~RUBY)
      div(class: :@card, data: { style: 'compact' }) { title }
    RUBY
  end

  def test_leaves_a_style_keyword_to_anything_but_an_element_alone
    assert_no_offenses(<<~RUBY)
      render Components::Card::List.new(style: :compact)
      badge(style: :warning)
      form.div(style: 'x')
    RUBY
  end

  private

    # The project's own Ruby, parsed as `bin/rubocop` parses it (TargetRubyVersion 4.0).
    def target_ruby_version = 4.0
    def parser_engine = :parser_prism

    def cop_class = RuboCop::Cop::Codaset::InlineStyleAttribute
end
