# frozen_string_literal: true

require 'test_helper'
require_relative '../test_helpers/phlex_render_test_helper'

# The three components this replaced each typed their positionals, so a wrong chain could not be
# built. Collapsing them to one array prop gave that up until a review caught it — these pin it,
# because the failure is quiet: a chain in the wrong order renders a form posting to the wrong
# route AND showing the wrong name to type, which is the one value the gate compares against.
class Components::ConfirmDeleteTest < ActiveSupport::TestCase
  include PhlexRenderTestHelper

  test 'the chain is typed per element, not merely as an array' do
    assert_raises Literal::TypeError do
      Components::ConfirmDelete.new(%w[not a record], label: 'Delete organisation')
    end
  end

  test 'an empty chain is refused rather than rendering a form posting nowhere' do
    assert_raises ArgumentError do
      render_module(Components::ConfirmDelete.new([], label: 'Delete nothing'))
    end
  end

  test 'the expected name and the typed prompt both come from the record being deleted' do
    org = organisations(:acme)
    project = Project.create!(name: 'Roadrunner', organisation: org)
    html = render_module(Components::ConfirmDelete.new([org, project], label: 'Delete project'))

    assert_equal project.name, html.at_css('confirm-delete')['data-expected-name']
    assert_equal project.name, html.at_css('label code').text
    assert_equal 'Delete project', html.at_css('input[type=submit]')['value']
    assert_equal 'disabled', html.at_css('input[type=submit]')['disabled']
  end

  test 'a name that was never saved is not the one asked for' do
    org = organisations(:acme)
    org.name = ''
    html = render_module(Components::ConfirmDelete.new([org], label: 'Delete organisation'))

    assert_equal 'Acme', html.at_css('confirm-delete')['data-expected-name']
    assert_equal 'Acme', html.at_css('label code').text
  end
end
