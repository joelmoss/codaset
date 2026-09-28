# frozen_string_literal: true

module Broker
  # What the Workroom access page shows for a user's Macs (design D10, D11; eng R38): each active
  # Mac with its open remote workrooms, and each removed Mac with a status that never claims more
  # than is true. Two grouped queries, whatever the number of Macs.
  class AccessSummary
    Row = Data.define(:device, :workrooms, :status)

    def initialize(user, now: Time.current)
      @user = user
      @now = now
    end

    def active = devices.active.map { Row.new(it, open_counts.fetch(it.id, 0), nil) }

    def removed = devices.removed.map { Row.new(it, nil, removed_status(it)) }

    private

      def devices = @user.devices.order(created_at: :desc)

      def open_counts
        @open_counts ||= @user.workroom_grants.open.group(:device_id).count
      end

      def cut_off_grants
        @user.workroom_grants.where(state: 'cancelled', state_reason: 'device_removed')
      end

      def cut_off_counts = @cut_off_counts ||= cut_off_grants.group(:device_id).count

      # Devices with cut-off tokens still waiting to be revoked (and not yet expired).
      def still_cutting_off
        @still_cutting_off ||= IssuedToken.where(workroom_grant: cut_off_grants, revoked_at: nil)
                                          .where.not(revoke_requested_at: nil).unexpired(@now)
                                          .joins(:workroom_grant).distinct
                                          .pluck('workroom_grants.device_id').to_set
      end

      def removed_status(device)
        prefix = "Signed out #{device.removed_at.strftime('%-d %b')}"
        if device.removed_scope == 'sign_out'
          return "#{prefix} · #{kept_access(open_counts.fetch(device.id,
                                                              0))}"
        end

        count = cut_off_counts.fetch(device.id, 0)
        if still_cutting_off.include?(device.id)
          return "#{prefix} · cutting off #{workrooms(count)}"
        end

        "#{prefix} · #{workrooms(count)} cut off from GitHub"
      end

      def kept_access(count)
        return 'its 1 remote workroom keeps its GitHub access' if count == 1

        "its #{workrooms(count)} keep their GitHub access"
      end

      def workrooms(count) = "#{count} remote workroom#{'s' if count != 1}"
  end
end
