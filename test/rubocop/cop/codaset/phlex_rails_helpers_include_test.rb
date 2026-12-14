# frozen_string_literal: true

require 'test_helper'
require 'rubocop'
require 'rubocop/minitest/assert_offense'
require Rails.root.join('lib/rubocop/cop/codaset/phlex_rails_helpers_include')

class RuboCop::Cop::Codaset::PhlexRailsHelpersIncludeTest < Minitest::Test
  include RuboCop::Minitest::AssertOffense

  def test_flags_including_the_route_helpers
    assert_offense(<<~RUBY)
      class Views::Cards::Show < Views::Application
        include Phlex::Rails::Helpers::Routes
                ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Call `view_context.some_path(...)` instead of including `Phlex::Rails::Helpers::Routes`. (An output or builder helper, which only the adapter can render, belongs in `AllowedHelpers` instead.)
      end
    RUBY
    assert_no_corrections
  end

  def test_flags_a_value_helper_naming_the_view_context_call
    assert_offense(<<~RUBY)
      include ::Phlex::Rails::Helpers::TimeAgoInWords
              ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Call `view_context.time_ago_in_words` instead of including `Phlex::Rails::Helpers::TimeAgoInWords`. (An output or builder helper, which only the adapter can render, belongs in `AllowedHelpers` instead.)
    RUBY
  end

  def test_flags_each_value_helper_in_a_multi_module_include
    assert_offense(<<~RUBY)
      include Phlex::Rails::Helpers::FormWith, Phlex::Rails::Helpers::AssetURL
                                               ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^ Call `view_context.asset_url` instead of including `Phlex::Rails::Helpers::AssetURL`. (An output or builder helper, which only the adapter can render, belongs in `AllowedHelpers` instead.)
    RUBY
  end

  def test_allows_output_and_builder_yielding_helpers_which_only_the_adapter_can_render
    assert_no_offenses(<<~RUBY)
      include Phlex::Rails::Helpers::FormWith
      include Phlex::Rails::Helpers::ButtonTo
      include Phlex::Rails::Helpers::CSRFMetaTags
    RUBY
  end

  def test_rejects_the_helpers_proxy
    assert_offense(<<~RUBY)
      helpers.card_path(card)
      ^^^^^^^ Use `view_context` instead of `helpers`.
    RUBY
    assert_no_offenses('view_context.card_path(card)')
  end

  def test_leaves_other_includes_alone
    assert_no_offenses(<<~RUBY)
      include Phlexible::Rails::AElement
      include Proscenium::Phlex::CssModules
    RUBY
  end

  private

    # The project's own Ruby, parsed as `bin/rubocop` parses it (TargetRubyVersion 4.0).
    def target_ruby_version = 4.0
    def parser_engine = :parser_prism

    def cop_class = RuboCop::Cop::Codaset::PhlexRailsHelpersInclude

    # The project's own setting, so the test exercises what `bin/rubocop` runs with.
    def cop_config
      YAML.safe_load_file(Rails.root.join('.rubocop.yml'), aliases: true)
          .fetch(cop_class.cop_name).slice('AllowedHelpers')
    end
end
