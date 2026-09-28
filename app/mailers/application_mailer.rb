# frozen_string_literal: true

class ApplicationMailer < ActionMailer::Base
  default from: 'Codaset <no-reply@codaset.dev>'
  layout 'mailer'
end
