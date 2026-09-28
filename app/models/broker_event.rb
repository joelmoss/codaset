# frozen_string_literal: true

# Append-only audit of sensitive Workroom broker events (CEO review O1): Macs registered and
# removed, grants created and ended (with the reason), sign-ins and account links. Not shown to
# users; it answers "which Mac created this workroom, and when was it cut off" after logs roll over.
#
# Kept at least 90 days. There is no scheduler, so old rows are purged while the broker is in use
# (on each mint), at most PURGE_BATCH rows at a time so accumulated history cannot stall a request.
class BrokerEvent < ApplicationRecord
  RETENTION = 90.days
  PURGE_BATCH = 1_000

  validates :action, presence: true

  def self.record!(action, user_id: nil, device_id: nil, workroom_grant_id: nil, **metadata)
    create!(action:, user_id:, device_id:, workroom_grant_id:, metadata:)
  end

  def self.purge_old!(now = Time.current)
    ids = where(created_at: ...(now - RETENTION)).order(:created_at).limit(PURGE_BATCH).pluck(:id)
    where(id: ids).delete_all
  end
end
