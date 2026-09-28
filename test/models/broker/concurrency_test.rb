# frozen_string_literal: true

require 'test_helper'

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
  end
end
