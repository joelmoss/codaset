# frozen_string_literal: true

require 'test_helper'
require 'open3'

# Only production sends real mail. Test and development deliver with :test, which keeps messages in
# memory, so neither can reach Resend even though the `smtp` credentials are readable everywhere.
class MailDeliveryTest < ActiveSupport::TestCase
  SCRIPT = <<~RUBY
    mailer = ActionMailer::Base
    puts "mail: \#{mailer.delivery_method} \#{mailer.perform_deliveries} \#{mailer.smtp_settings[:address]}"
  RUBY

  test 'the test environment keeps mail in memory' do
    assert_equal :test, ActionMailer::Base.delivery_method
  end

  test 'development keeps mail in memory, with deliveries off' do
    output, status = Open3.capture2({ 'RAILS_ENV' => 'development' }, 'bin/rails', 'runner', SCRIPT,
                                    chdir: Rails.root.to_s)

    assert_predicate status, :success?
    _, method, deliveries, address = output.lines.grep(/\Amail: /).last.split
    assert_equal 'test', method
    assert_equal 'false', deliveries
    assert_not_equal 'smtp.resend.com', address
  end
end
