# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/symbol_form_field_name')

class RuboCop::Cop::Codaset::SymbolFormFieldNameTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  def test_flags_a_symbol_name_on_an_input_and_corrects_it_to_a_string
    assert_offense(<<~RUBY)
      input(type: :hidden, name: :status_id, value:)
                                 ^^^^^^^^^^ Use a string for `name:`; Phlex dasherises symbols, so `:status_id` posts `status-id`.
    RUBY
    assert_correction(<<~RUBY)
      input(type: :hidden, name: 'status_id', value:)
    RUBY
  end

  def test_flags_select_textarea_and_button
    assert_offense(<<~RUBY)
      select(name: :outcome) { options }
                   ^^^^^^^^ Use a string for `name:`; Phlex dasherises symbols, so `:outcome` posts `outcome`.
      textarea(name: :body_text)
                     ^^^^^^^^^^ Use a string for `name:`; Phlex dasherises symbols, so `:body_text` posts `body-text`.
      button(type: :submit, name: :commit) { 'Save' }
                                  ^^^^^^^ Use a string for `name:`; Phlex dasherises symbols, so `:commit` posts `commit`.
    RUBY
  end

  def test_allows_a_string_or_computed_name
    assert_no_offenses(<<~RUBY)
      input(name: 'card[status_id]')
      input(name: field_name)
      select(name: "card[\#{attribute}]")
    RUBY
  end

  def test_leaves_other_attributes_elements_and_receivers_alone
    assert_no_offenses(<<~RUBY)
      input(type: :hidden, id: :status_id)
      div(name: :panel)
      form.input(name: :status_id)
    RUBY
  end

  private

    # The project's own Ruby, parsed as `bin/rubocop` parses it (TargetRubyVersion 4.0).
    def target_ruby_version = 4.0
    def parser_engine = :parser_prism

    def cop_class = RuboCop::Cop::Codaset::SymbolFormFieldName
end
