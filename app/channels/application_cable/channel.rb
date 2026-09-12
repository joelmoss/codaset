# frozen_string_literal: true

module ApplicationCable
  # Base channel. Its one job beyond ActionCable's own is restoring Current.session around every
  # entry point.
  #
  # Cable callbacks do not run through ApplicationController, so none of the request-cycle setup
  # applies and Current is empty by default. That matters more than it looks:
  # `Card#organisation_id_authorised_for_current_user` returns early when Current.user is nil, so
  # the cross-tenant check does not run at all, and `Card#transition_metadata` records
  # `actor_id: nil`, corrupting the audit trail. Both failures are silent.
  #
  # ## Why these are callbacks and not a wrapper around subscribe_to_channel
  #
  # The obvious implementation — override `subscribe_to_channel` and wrap it — does not work, and
  # fails in a way that looks fine in a channel unit test.
  #
  # Rails registers its own around callback first (`action_cable.set_work_hooks` in
  # actioncable/lib/action_cable/engine.rb, with `prepend: true`) which wraps the chain in
  # `app.executor.wrap`. The executor **resets CurrentAttributes**. So anything set outside
  # `run_callbacks :subscribe` is wiped before `subscribed` ever runs:
  #
  #   subscribe_to_channel
  #     └─ [outer wrapper sets Current]        ← wiped by the next line
  #        └─ run_callbacks :subscribe
  #             └─ executor.wrap  ← resets CurrentAttributes
  #                  └─ our around callback   ← so it has to be set HERE
  #                       └─ subscribed
  #
  # Registering without `prepend: true` appends us after the executor wrap, which puts us inside
  # it. `perform_action` is different: its executor wrap comes from the server Worker's `:work`
  # callback, which sits *outside* the method, so overriding it directly is already inside.
  class Channel < ActionCable::Channel::Base
    set_callback :subscribe, :around, :with_current_session
    set_callback :unsubscribe, :around, :with_current_session

    def perform_action(data) = with_current_session { super }

    private

      def with_current_session(&)
        Current.set(session: connection.current_session, &)
      end
  end
end
