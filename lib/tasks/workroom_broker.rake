# frozen_string_literal: true

namespace :workroom_broker do
  desc 'Revoke every live Workroom broker token. Rollback only: run after reverting the deploy, ' \
       'from the pre-revert commit (see docs/workroom-broker-runbook.md)'
  task revoke_all_tokens: :environment do
    revoked, failed = IssuedToken.revoke_all!
    puts "Revoked #{revoked} token(s); #{failed} failed."
    abort 'Some tokens could not be revoked: re-run the task.' if failed.positive?
  end
end
