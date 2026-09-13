# frozen_string_literal: true

# Captures the stream head ids a synced page depends on, *before* the page's data is queried.
#
#   class CardsController < ApplicationController
#     include ControllerConcerns::SyncFragment
#     syncs :index, :show
#
#     private
#
#       def sync_stream_names
#         case action_name
#         when 'index' then Sync::Streams.for_user(Current.user)
#         when 'show' then [Sync::Streams.for_record(params[:id])]
#         end
#       end
#   end
#
# ## Why the ordering is the whole point
#
# A client stores the head id the page was rendered with and refetches when the server's id moves
# past it. Read the head *after* the rows and you can hand someone old HTML stamped with a new id:
# they believe they are current, and nothing will ever tell them otherwise. That is the one failure
# in this design with no self-correcting path. The other direction is harmless — an id older than
# the HTML costs one redundant refetch.
#
#   read head ─▶ query rows ─▶ render     ✅ id ≤ content, worst case a wasted refetch
#   query rows ─▶ read head ─▶ render     ❌ id > content, client is wedged forever
#
# ## Why this wraps set_resource instead of just prepending a filter
#
# ControllerConcerns::Crud loads @resource in its own `before_action`, so `show` has already
# queried the card by the time any normal filter of ours could run. A `prepend_before_action` runs
# before ApplicationController's `require_authentication` instead, which leaves Current.user nil —
# and `index` needs it to name its streams. Neither filter position works for both actions.
#
# So the wrap goes on the data load itself, through a *prepended module* rather than a plain
# override. Prepending puts it ahead of the controller's own `set_resource` as well as Crud's, so
# the ordering holds no matter which order the concerns were included in — otherwise this
# correctness property would rest on the order of two `include` lines, where getting it wrong is
# silent. `capture_sync_heads` is memoized, so whichever route reaches it first wins.
module ControllerConcerns::SyncFragment
  extend ActiveSupport::Concern

  # Prepended, so it wraps every set_resource below it in the chain regardless of include order.
  module HeadBeforeData
    def set_resource
      capture_sync_heads if sync_action?
      super if defined?(super)
    end
  end

  included do
    class_attribute :sync_actions, instance_writer: false, default: []

    prepend HeadBeforeData

    before_action :capture_sync_heads, if: :sync_action?
    before_action :render_sync_fragment_bare, if: :sync_fragment?
    helper_method :sync_heads, :sync_fragment? if respond_to?(:helper_method)
  end

  class_methods do
    # Declares which actions render a synced region.
    def syncs(*actions)
      self.sync_actions = actions.map(&:to_s).freeze
    end
  end

  # Stream name => head id, as of before this request touched the database. nil for a stream
  # nothing has written to yet, and for every stream when the store is unreachable — in both cases
  # the client treats its own held id as unknown and refetches on the first signal.
  def sync_heads = @sync_heads ||= {}

  # True when this request is the client asking for its own fragment back. The view renders only
  # the `<sync-stream>` element in that case, and the response skips the layout.
  #
  # It is the *same action*, rendering the *same component*, from the *same query string* — which
  # is the point. A separate refetch endpoint would be a second definition of what the page shows,
  # and the two would drift.
  def sync_fragment? = sync_action? && params[:sync_fragment].present?

  private

    # `@layout = false` would not work here: AutoLayout does
    # `controller_assigned_layout || resolved_layout`, so a falsy assignment falls through to the
    # default layout. It has to be an actual layout class that renders nothing but its content.
    def render_sync_fragment_bare = @layout = Views::Layouts::Bare

    def sync_action? = sync_actions.include?(action_name)

    def capture_sync_heads
      return @sync_heads if @sync_heads

      names = Array(sync_stream_names).compact
      @sync_heads = names.empty? ? {} : Sync::Stream.head(names)
    end

    def sync_stream_names
      raise NotImplementedError, "#{self.class} must implement #sync_stream_names"
    end
end
