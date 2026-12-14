# frozen_string_literal: true

require 'test_helper'
require 'prism'

class SourceConventionsTest < ActiveSupport::TestCase
  test 'only mail uses ERB templates' do
    templates = Rails.root.glob('app/{views,components}/**/*.erb')
    mail = Rails.root.glob('app/views/{layouts/mailer.*,*_mailer/**/*}.erb')

    assert_empty templates - mail, 'Use a Phlex view or component'
  end

  test 'exceptions to project cops explain why the write or rendering is safe' do
    missing = Rails.root.glob('{app,config,lib,test}/**/*.{rb,rake}').flat_map do |path|
      Prism.parse_file_comments(path.to_s).filter_map do |comment|
        directive, reason = comment.slice.split(/\s+--\s+/, 2)
        next if !directive.match?(%r{\A#\s*rubocop:(?:disable|todo)\s+.*\bCodaset/})
        next if reason.present?

        "#{path.relative_path_from(Rails.root)}:#{comment.location.start_line}"
      end
    end

    assert_empty missing, 'Add -- <reason> to the RuboCop directive'
  end
end
