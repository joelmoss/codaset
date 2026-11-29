# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/phlex_plain_heredoc')

class RuboCop::Cop::Codaset::PhlexPlainHeredocTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  def test_drops_plain_when_it_is_an_element_blocks_only_expression
    assert_offense(<<~RUBY)
      p do
        plain <<~_
        ^^^^^ Drop `plain`: the block's heredoc renders on its own.
          You have no projects yet.
        _
      end
    RUBY
    assert_correction(<<~RUBY)
      p do
        <<~_
          You have no projects yet.
        _
      end
    RUBY
  end

  def test_drops_plain_and_renames_a_prose_delimiter_together
    assert_offense(<<~RUBY)
      p do
        plain <<~TEXT
        ^^^^^ Drop `plain`: the block's heredoc renders on its own.
              ^^^^^^^ Use `_` as the delimiter for a prose heredoc, not `TEXT`.
          You have no projects yet.
        TEXT
      end
    RUBY
    assert_correction(<<~RUBY)
      p do
        <<~_
          You have no projects yet.
        _
      end
    RUBY
  end

  def test_drops_a_parenthesised_plain_around_a_squished_heredoc
    assert_offense(<<~RUBY)
      span { plain(<<~_.squish) }
             ^^^^^ Drop `plain`: the block's heredoc renders on its own.
        Two lines of
        copy.
      _
    RUBY
    assert_correction(<<~RUBY)
      span { <<~_.squish }
        Two lines of
        copy.
      _
    RUBY
  end

  def test_renames_the_delimiter_of_a_bare_prose_heredoc_in_an_element_block
    assert_offense(<<~RUBY)
      p(class: 'lead') do
        <<~TEXT.squish
        ^^^^^^^ Use `_` as the delimiter for a prose heredoc, not `TEXT`.
          Workroom is an open source development environment.
        TEXT
      end
    RUBY
    assert_correction(<<~RUBY)
      p(class: 'lead') do
        <<~_.squish
          Workroom is an open source development environment.
        _
      end
    RUBY
  end

  def test_renames_the_delimiter_of_an_interleaved_plain_heredoc_but_keeps_the_plain
    assert_offense(<<~RUBY)
      p(class: 'definition') do
        plain 'A '
        dfn { 'workroom' }
        plain ' '
        plain <<~TEXT.squish
              ^^^^^^^ Use `_` as the delimiter for a prose heredoc, not `TEXT`.
          is your own copy of a project for one task.
        TEXT
      end
    RUBY
    assert_correction(<<~RUBY)
      p(class: 'definition') do
        plain 'A '
        dfn { 'workroom' }
        plain ' '
        plain <<~_.squish
          is your own copy of a project for one task.
        _
      end
    RUBY
  end

  def test_flags_but_does_not_correct_a_delimiter_when_a_body_line_is_itself_an_underscore
    assert_offense(<<~RUBY)
      p do
        <<~TEXT
        ^^^^^^^ Use `_` as the delimiter for a prose heredoc, not `TEXT`.
          snake
          _
        TEXT
      end
    RUBY
    assert_no_corrections
  end

  def test_flags_consecutive_plain_strings_that_make_up_the_whole_block
    assert_offense(<<~RUBY)
      p do
        plain 'Deleting this organisation also deletes all of its projects and cards. '
        ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Collapse consecutive `plain` strings into one heredoc as the block body.
        plain 'This cannot be undone.'
      end
    RUBY
    assert_no_corrections
  end

  def test_leaves_plain_strings_interleaved_with_elements_alone
    assert_no_offenses(<<~RUBY)
      p do
        plain 'Inline '
        code { ":root[data-theme='dark']" }
        plain ' forces the dark palette without touching markup.'
      end
    RUBY
  end

  def test_leaves_plain_alone_beside_an_element_render_or_helper_call
    assert_no_offenses(<<~RUBY)
      p do
        strong { 'Note:' }
        plain <<~_
          this cannot be undone.
        _
      end
      p do
        plain 'Last changed '
        plain view_context.time_ago_in_words(updated_at)
      end
    RUBY
  end

  def test_leaves_interpolated_plain_strings_alone
    assert_no_offenses(<<~RUBY)
      p do
        plain "\#{count} cards "
        plain 'moved.'
      end
    RUBY
  end

  def test_allows_a_non_prose_delimiter_and_the_underscore_itself
    assert_no_offenses(<<~RUBY)
      pre do
        code do
          <<~JS
            document.documentElement.dataset.theme = 'dark'
          JS
        end
      end
      p do
        <<~_
          Plain prose.
        _
      end
    RUBY
  end

  def test_leaves_heredocs_outside_phlex_text_positions_alone
    assert_no_offenses(<<~RUBY)
      NAV_SCRIPT = <<~JS
        nav()
      JS
      MESSAGE = <<~TEXT
        Not Phlex text.
      TEXT
      panel_head('stages-title', 'Stages', <<~TEXT.squish)
        A helper argument.
      TEXT
      render Components::Card::List.new do
        plain <<~_
          Not an element block, so plain stays.
        _
      end
    RUBY
  end

  private

    # The project's own Ruby, parsed as `bin/rubocop` parses it (TargetRubyVersion 4.0).
    def target_ruby_version = 4.0
    def parser_engine = :parser_prism

    def cop_class = RuboCop::Cop::Codaset::PhlexPlainHeredoc

    # The project's own setting, so the test exercises what `bin/rubocop` runs with.
    def cop_config
      YAML.safe_load_file(Rails.root.join('.rubocop.yml'), aliases: true)
          .fetch(cop_class.cop_name).slice('AllowedDelimiters')
    end
end
