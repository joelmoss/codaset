# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/pui_class_name')

class RuboCop::Cop::Codaset::PuiClassNameTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  def test_flags_a_pui_class_name
    assert_offense(<<~RUBY)
      li(class: 'pui-dropdown-item') { title }
                ^^^^^^^^^^^^^^^^^^^ #{msg}
      li(class: :'pui-item')
                ^^^^^^^^^^^ #{msg}
    RUBY
  end

  def test_flags_a_pui_class_among_others
    assert_offense(<<~RUBY)
      div(class: 'row pui-row')
                 ^^^^^^^^^^^^^ #{msg}
      div(class: [:@row, 'pui-row'])
                         ^^^^^^^^^ #{msg}
      div(class: "row \#{'pui-row' if open}")
                        ^^^^^^^^^ #{msg}
    RUBY
  end

  def test_accepts_other_class_names
    assert_no_offenses(<<~RUBY)
      li(class: :@item)
      div(class: 'row open')
      div(class: 'spui-x')
      div(data: { pui: 'x' }, id: 'pui-dropdown')
      render Proscenium::UI::Dropdown.new(class: :@menu)
    RUBY
  end

  private

    # The project's own Ruby, parsed as `bin/rubocop` parses it (TargetRubyVersion 4.0).
    def target_ruby_version = 4.0
    def parser_engine = :parser_prism

    def cop_class = RuboCop::Cop::Codaset::PuiClassName
    def msg = RuboCop::Cop::Codaset::PuiClassName::MSG
end
