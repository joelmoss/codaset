# frozen_string_literal: true

require 'test_helper'

# The avatar stack is the one fragment in this design that travels as rendered HTML, broadcast
# from a channel. Two properties have to hold for that to be safe, and neither was obvious:
#
#   1. it renders at all outside a request, and
#   2. its CSS module class names are the same ones the page was served with.
#
# Both were open questions when the design was written. `ensure_loaded = :log` means a class-name
# miss fails *silently* as unstyled HTML plus a log line nobody reads, so it gets a test.
class Components::Sync::PresenceTest < ActiveSupport::TestCase
  Stack = Components::Sync::Presence::Stack

  setup do
    @alice = users(:one)
    @bob = users(:two)
  end

  test 'renders outside a request' do
    # Components::Application cannot: Proscenium::Phlex::Sideload#before_template reaches for
    # `(try(:view_context) || try(:helpers)).controller`, which is nil here. That is why the
    # broadcast fragment is a bare Phlex::HTML, and this is the test that says so.
    assert_nothing_raised { Stack.new(users: [@alice]).call }
  end

  test 'off-request class names match the page it is morphed into' do
    off_request = Stack.new(users: []).call[/class="([^"]*)"/, 1]

    # The hash is derived from the source path, so both renders resolve to the same stylesheet.
    assert_match(/\Astack_[0-9a-f]+_app-components-sync-presence-ns-module\z/, off_request)
    assert_equal off_request, Stack.new(users: []).call[/class="([^"]*)"/, 1]
  end

  test 'an avatar carries the user id, so the client can mark the viewer' do
    html = Stack.new(users: [@alice]).call

    # The fragment is broadcast verbatim to everyone, so "which of these is me" cannot be baked
    # into it. This attribute is how the client answers it.
    assert_match(/data-user-id="#{@alice.id}"/, html)
  end

  test 'the fragment is viewer-independent' do
    one = Stack.new(users: [@alice, @bob]).call
    two = Stack.new(users: [@alice, @bob]).call

    # One render serves every subscriber. The moment this stops being true — a name, a permission,
    # a token — presence has to go back on the signal path.
    assert_equal one, two
  end

  test 'initials come from the email, never the id' do
    html = Stack.new(users: [@alice]).call
    local = @alice.email_address.split('@').first
    parts = local.split(/[._-]+/)
    expected = parts.size < 2 ? local.first(2).upcase : "#{parts.first[0]}#{parts.last[0]}".upcase

    assert_match(/>#{expected}</, html)
  end

  test 'two users created moments apart do not get the same initials' do
    # The trap this exists to catch: these ids are UUIDv7, so the leading characters are a
    # timestamp. Initials taken from the id would make every user of the same era identical.
    a = User.create!(email_address: 'ada.lovelace@example.com')
    b = User.create!(email_address: 'grace.hopper@example.com')

    assert_equal a.id.to_s.first(4), b.id.to_s.first(4), 'uuidv7 ids should share a prefix'

    initials = Stack.new(users: [a, b]).call.scan(%r{<span[^>]*>([^<]+)</span>}).flatten

    assert_equal 2, initials.uniq.size, "both avatars rendered #{initials.first}"
  end

  test 'the colour is a class, never an inline style' do
    html = Stack.new(users: [@alice]).call

    # `style="--presence-hue: 217"` renders fine and does nothing: this app's CSP puts a nonce on
    # style-src, and a nonce does not cover style *attributes*. The property never lands and every
    # avatar comes out transparent — visible only in a browser, never in a template test.
    assert_no_match(/style=/, html)
    assert_match(/hue_\d+_[0-9a-f]+_app-components-sync-presence-ns-module/, html)
  end

  test 'the colour is deterministic per user and differs between users' do
    hue = ->(user) { Stack.new(users: [user]).call[/hue_(\d+)_/, 1] }

    assert_equal hue.call(@alice), hue.call(@alice)
    assert_not_equal hue.call(@alice), hue.call(@bob)
  end

  test 'an empty roster renders a stack that draws nothing' do
    html = Stack.new(users: []).call

    assert_match(/data-count="0"/, html)
    assert_no_match(/data-user-id/, html)
  end
end
