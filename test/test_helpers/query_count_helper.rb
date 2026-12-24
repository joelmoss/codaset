# frozen_string_literal: true

# Counts the queries a block runs, to compare a page's before and after adding rows to it.
module QueryCountHelper
  def count_queries(&)
    count = 0
    counter = ->(*, payload) { count += 1 if !payload[:name].in?(%w[SCHEMA TRANSACTION]) }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record', &)
    count
  end
end
