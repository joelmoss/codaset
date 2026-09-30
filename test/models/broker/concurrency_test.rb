# frozen_string_literal: true

require 'test_helper'
require 'active_support/cache/solid_cache_store'

module Broker
  # Real PostgreSQL row locks on independent connections: the mint/cancel ordering (eng R20), the
  # single-flight user-token refresh (eng R6) and concurrent enrolment.
  class ConcurrencyTest < ActiveSupport::TestCase
    self.use_transactional_tests = false

    setup do
      @user = users(:one)
      @device = broker_device(@user)
      @identity = broker_identity(@user)
    end

    # Nothing rolls back without a transaction, so remove what each test made.
    teardown do
      grants = WorkroomGrant.where(user: @user)
      IssuedToken.where(workroom_grant: grants).delete_all
      grants.delete_all
      Device.where(user: @user).delete_all
      GithubIdentity.where(user: @user).delete_all
      BrokerEvent.where(user_id: @user.id).delete_all
    end

    test 'a cancel that waits for a mint still revokes the token the mint saved' do
      grant = broker_grant(device: @device)
      stub_user_repository(push: true)
      stub_mint(token: 'ghs_raced')

      grant.with_lock do
        cancel = Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            other = WorkroomGrant.find(grant.id)
            other.with_lock { other.transition!('cancelled', 'workroom_destroyed') }
          end
        end
        sleep 0.2
        assert_predicate cancel, :alive?, 'cancel should wait for the grant lock'
        # This lock stands in for the mint: save a token, then let the cancel in.
        grant.issued_tokens.create!(token: 'ghs_raced', expires_at: 1.hour.from_now)
        @cancel = cancel
      end
      @cancel.join

      token = grant.issued_tokens.sole

      assert_predicate grant.reload, :cancelled?
      assert_not_nil token.revoke_requested_at
    end

    test 'a mint that waits for a cancel is refused' do
      grant = broker_grant(device: @device)
      stub_user_repository(push: true)
      stub_mint

      result = nil
      grant.with_lock do
        mint = Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            Access.mint!(WorkroomGrant.find(grant.id))
          rescue Refusal => e
            result = e.code
          end
        end
        sleep 0.2
        grant.transition!('cancelled', 'workroom_destroyed')
        @mint = mint
      end
      @mint.join

      assert_equal :grant_ended, result
      assert_equal 0, grant.issued_tokens.count
    end

    test 'two refreshes at once make one GitHub call and share the new token' do
      @identity.update!(access_token_expires_at: 1.minute.ago)
      stub = stub_request(:post, 'https://github.com/login/oauth/access_token').to_return do
        sleep 0.2
        { headers: json_headers,
          body: { access_token: 'gho_once', expires_in: 28_800,
                  refresh_token: 'ghr_once' }.to_json }
      end

      tokens = Array.new(2) do
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            GithubApp.user_token_for(GithubIdentity.find(@identity.id))
          end
        end
      end.map(&:value)

      assert_equal %w[gho_once gho_once], tokens
      assert_requested stub, times: 1
    end

    test 'two agents redeeming one code: exactly one enrols' do
      grant, code = WorkroomGrant.create_with_code!(user: @user, device: @device,
                                                    workroom_id: SecureRandom.uuid,
                                                    repository_id: 1, repository_full_name: 'a/b',
                                                    installation_id: 2)
      proofs = Array.new(2) do
        key = broker_key
        Struct.new(:jwk, :thumbprint).new(broker_jwk(key), Proof.thumbprint(broker_jwk(key)))
      end

      results = proofs.map do |proof|
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            Grants.enrol!(code:, workroom_id: grant.workroom_id, proof:)
            :enrolled
          rescue Refusal
            :refused
          end
        end
      end.map(&:value)

      assert_equal %i[enrolled refused], results.sort
    end

    # Solid Cache's own unless_exist is a SELECT … FOR UPDATE, which locks nothing while the row
    # does not exist, then an upsert: two first writers both win. Twenty rounds, on the real store.
    test 'two first writers of one replay key: exactly one wins, on Solid Cache' do
      store = ActiveSupport::Cache::SolidCacheStore.new(namespace: 'broker-race-test')
      keys = Array.new(20) { "race:#{SecureRandom.hex(8)}" }

      winners = keys.map do |key|
        start = Queue.new
        writers = Array.new(2) do
          Thread.new do
            ActiveRecord::Base.connection_pool.with_connection do
              start.pop
              Broker.write_once(key, expires_in: 1.minute, cache: store)
            end
          end
        end
        2.times { start << true }
        writers.map(&:value).count(true)
      end

      assert_equal [1] * 20, winners
    ensure
      keys&.each { store.delete(it) }
    end

    test 'the push check runs without holding the user identity lock' do
      grant = broker_grant(device: @device)
      locked = nil
      stub_request(:get, "#{GITHUB_API}/repositories/4242").to_return do
        locked = locked_elsewhere?(GithubIdentity, @identity.id)
        { headers: json_headers,
          body: { id: 4242, full_name: 'acme/api', permissions: { push: true } }.to_json }
      end
      stub_mint

      Access.mint!(WorkroomGrant.find(grant.id))

      assert_not_nil locked, 'the lock probe never ran'
      assert_not locked
    end

    test 'housekeeping runs after the mint releases its grant lock' do
      grant = broker_grant(device: @device)
      stub_user_repository(push: true)
      stub_mint
      locked = nil
      probe = method(:locked_elsewhere?)
      original = BrokerEvent.method(:purge_old!)
      BrokerEvent.define_singleton_method(:purge_old!) do |now|
        locked = probe.call(WorkroomGrant, grant.id)
        original.call(now)
      end
      begin
        Access.mint!(WorkroomGrant.find(grant.id))
      ensure
        BrokerEvent.define_singleton_method(:purge_old!, original)
      end

      assert_not_nil locked, 'the lock probe never ran'
      assert_not locked
    end

    test 'a grant created while its Mac is cut off is refused' do
      stub_installation_lookup
      stub_request(:get, "#{GITHUB_API}/repos/acme/api").to_return(
        headers: json_headers,
        body: { id: 4242, full_name: 'acme/api', permissions: { push: true } }.to_json
      )
      stub_mint
      stub_revoke

      @device.with_lock do
        create = Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            Grants.create!(device: Device.find(@device.id), full_name: 'acme/api',
                           workroom_id: SecureRandom.uuid)
            :created
          rescue Refusal => e
            e.code
          end
        end
        sleep 0.3
        assert_predicate create, :alive?, 'grant creation should wait for the device lock'
        @device.update!(removed_at: Time.current, removed_scope: 'cut_off')
        @create = create
      end
      result = @create.value

      assert_equal :unknown_key, result
      assert_equal 0, WorkroomGrant.where(device: @device).count
    end

    test 'one key enrolled with two codes is refused, not a 500' do
      codes = Array.new(2) do
        WorkroomGrant.create_with_code!(user: @user, device: @device,
                                        workroom_id: SecureRandom.uuid, repository_id: 1,
                                        repository_full_name: 'a/b', installation_id: 2)
      end
      key = broker_key
      proof = Struct.new(:jwk, :thumbprint).new(broker_jwk(key), Proof.thumbprint(broker_jwk(key)))
      (first, first_code), (second, second_code) = codes
      Grants.enrol!(code: first_code, workroom_id: first.workroom_id, proof:)

      refusal = assert_raises(Refusal) do
        Grants.enrol!(code: second_code, workroom_id: second.workroom_id, proof:)
      end

      assert_equal :invalid_request, refusal.code
      assert_predicate second.reload, :pending?
    end

    private

      # Whether another connection finds `model`'s row `id` locked.
      def locked_elsewhere?(model, id)
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            model.lock('FOR UPDATE NOWAIT').find(id)
            false
          rescue ActiveRecord::LockWaitTimeout
            true
          end
        end.value
      end
  end
end
