# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/phlex_tag_helper')

class RuboCop::Cop::Codaset::PhlexTagHelperTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  def test_flags_tag_element_with_a_block
    assert_offense(<<~RUBY)
      tag.div(class: :card) { title }
      ^^^^^^^^^^^^^^^^^^^^^ Use a Phlex element method (`div { ... }`), not the Rails `tag` helper.
    RUBY
    assert_no_corrections
  end

  def test_flags_tag_element_without_arguments
    assert_offense(<<~RUBY)
      tag.br
      ^^^^^^ Use a Phlex element method (`div { ... }`), not the Rails `tag` helper.
    RUBY
  end

  def test_flags_the_legacy_tag_form
    assert_offense(<<~RUBY)
      tag(:br)
      ^^^^^^^^ Use a Phlex element method (`div { ... }`), not the Rails `tag` helper.
    RUBY
  end

  def test_leaves_element_methods_alone
    assert_no_offenses(<<~RUBY)
      div(class: :card) { title }
    RUBY
  end

  def test_leaves_a_local_variable_or_block_parameter_called_tag_alone
    assert_no_offenses(<<~RUBY)
      tags.each { |tag| span { tag.name } }
      tag = card.tags.first
      span { tag.name }
    RUBY
  end

  def test_leaves_tag_on_another_receiver_alone
    assert_no_offenses(<<~RUBY)
      span { card.tag.name }
    RUBY
  end

  private

    # The project's own Ruby, parsed as `bin/rubocop` parses it (TargetRubyVersion 4.0).
    def target_ruby_version = 4.0
    def parser_engine = :parser_prism

    def cop_class = RuboCop::Cop::Codaset::PhlexTagHelper
end
