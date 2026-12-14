# frozen_string_literal: true

require 'test_helper'

# `pui-` is Proscenium UI's namespace, so the app's CSS never defines a `.pui-*` class: a name it
# coins can collide with one the gem adds later. Selecting the custom elements the gem defines
# (`pui-dropdown-container { … }`) is fine. Codaset/PuiClassName covers class names in Phlex.
class PuiNamespaceTest < ActiveSupport::TestCase
  CLASS_SELECTOR = /\.pui-[\w-]+/
  COMMENT = %r{/\*.*?\*/}m

  test 'the app CSS defines no pui-* classes' do
    offenders = Rails.root.glob('app/**/*.css').flat_map do |path|
      pui_classes(path.read).map { "#{path.relative_path_from(Rails.root)}: #{it}" }
    end

    assert_empty offenders, 'Use a CSS module class, not a pui-* name'
  end

  test 'finds a pui-* class selector, and not an element or a comment' do
    css = <<~CSS
      .pui-row { color: red; }
      pui-dropdown-container li { color: red; }
      /* .pui-old was renamed */
      .title.pui-open:hover { color: red; }
    CSS

    assert_equal %w[.pui-row .pui-open], pui_classes(css)
  end

  private

    def pui_classes(css) = css.gsub(COMMENT, '').scan(CLASS_SELECTOR)
end
