# frozen_string_literal: true

require 'test_helper'
require 'rake'
require 'test_helpers/api_test_helper'
require_relative '../test_helpers/dogfood_providers'

class DogfoodResetTest < ActiveSupport::TestCase
  include DogfoodProviders
  include ApiTestHelper::Contract
  include ActionCable::TestHelper
  include ActiveJob::TestHelper

  # Exercise real commits and independent sessions without disturbing the worker's fixtures.
  self.use_transactional_tests = false

  setup do
    @connection = ApplicationRecord.lease_connection
    @schema = "dogfood_#{SecureRandom.hex(8)}"
    @previous_path = @connection.schema_search_path
    @connection.create_schema(@schema)
    tables = @connection.tables
    keys = tables.flat_map { @connection.foreign_keys(it) }
    tables.each do |table|
      name = @connection.quote_table_name(table)
      @connection.execute("CREATE TABLE #{@schema}.#{name} (LIKE #{name} INCLUDING ALL)")
    end
    @connection.schema_search_path = @schema
    @connection.pool.internal_metadata.create_table_and_set_flags(Rails.env)
    keys.each { @connection.add_foreign_key(it.from_table, it.to_table, **it.options) }
  end

  teardown do
    @connection.schema_search_path = @previous_path
    @connection.drop_schema(@schema, if_exists: true)
  end

  test 'production refuses even an explicitly enabled reset before contacting providers' do
    environment = Rails.env
    old = Dataset.create!(imported_at: 1.day.ago)
    Rails.env = 'production'
    assert_includes reset(failure: true), 'limited to development and test'
    assert_not_requested :post, 'https://api.github.com/graphql'
    assert_equal old, Dataset.current
  ensure
    Rails.env = environment
  end

  # The settings for replacing `dataset`, as production has them.
  def in_production(dataset)
    environment = Rails.env
    ENV['DOGFOOD_REPLACE_DATASET'] = dataset.id
    @connection.pool.internal_metadata[:environment] = 'production'
    Rails.env = 'production'
    yield
  ensure
    Rails.env = environment
    ENV.delete('DOGFOOD_REPLACE_DATASET')
    Rails.application.config.x.access.policy = nil
  end

  test 'production is replaced once, by naming its dataset, and then never again' do
    github(workroom: [issue(1)])
    shortcut
    old = Dataset.create!(imported_at: 1.day.ago)
    in_production(old) do
      ENV['DOGFOOD_REPLACE_DATASET'] = SecureRandom.uuid
      assert_includes reset(failure: true), 'one replacement'

      ENV['DOGFOOD_REPLACE_DATASET'] = old.id
      assert_includes reset, 'Committed dataset'
      kept = Dataset.sole
      assert_not_equal old, kept
      assert_predicate kept, :permanent?

      [old.id, kept.id].each do |id|
        ENV['DOGFOOD_REPLACE_DATASET'] = id
        assert_includes reset(failure: true), 'permanent'
      end
      assert_equal kept, Dataset.sole
    end
    assert_requested :post, 'https://api.github.com/graphql', times: 7
  end

  test 'production is not replaced while people can still change it' do
    old = Dataset.create!(imported_at: 1.day.ago)
    in_production(old) do
      Rails.application.config.x.access.policy =
        PrivateAccess.new(ENV.to_h.merge('PRIVATE_ACCESS' => '1'))
      assert_includes reset(failure: true), 'PRIVATE_ACCESS=0'
    end
    assert_not_requested :post, 'https://api.github.com/graphql'
    assert_equal old, Dataset.sole
  end

  test 'a production replacement that fails can be tried again' do
    github
    shortcut
    old = Dataset.create!(imported_at: 1.day.ago)
    in_production(old) do
      assert_raises(Interrupt) { during_replacement { raise Interrupt } }
      assert_equal [old, false], [Dataset.sole, Dataset.sole.permanent?]
      assert_includes reset, 'Committed dataset'
    end
  end

  test 'lists what replacing the dataset would lose, without anybody’s text' do
    github(workroom: [issue(1), issue(2), issue(3), issue(4)])
    shortcut
    reset
    changes = -> { capture_io { Rake::Task['dogfood:changes'].execute }.first }
    assert_match(/\A0 cards changed .*\nNot listed: /, changes.call)

    operator = User.find_by!(email_address: ENV.fetch('DOGFOOD_OPERATOR_EMAIL'))
    one, two, three, four = %w[1 2 3 4].map { CardSource.find_by!(external_id: it).card }
    Card::AddComment.call(card: one, actor: operator, body: 'private words')
    Card::AddRelated.call(card: one.reload, actor: operator, related: two)
    Card::Move.call(card: three, actor: operator, to: three.status, before: four.id)
    Card::Destroy.call(card: four, actor: operator, title_digest: Card::Destroy.title_digest(four))
    Card.create!(title: 'private title', type: :bug, creator: operator,
                 organisation: one.organisation, project: one.project)
    personal = operator.personal_organisation
    project = Project.create!(name: 'private project', organisation: personal)
    ProjectAdmin.create!(project:,
                         organisation_membership: personal.organisation_memberships.sole)
    output = changes.call
    assert_match(%r{^WORK-1 joelmoss/workroom#1: commented on, .*add_related}, output)
    assert_match(%r{^WORK-3 joelmoss/workroom#3: saved$}, output)
    assert_match(/^WORK-5: created here/, output)
    assert_match(/^deleted: WORK-4$/, output)
    assert_match(/^projects added or changed: 1$/, output)
    assert_match(/^project admins added or changed: 1$/, output)
    assert_match(/^5 cards changed/, output)
    assert_not_includes output, 'private'
  end

  test 'a local reset refuses a production database or missing environment' do
    old = Dataset.create!(imported_at: 1.day.ago)
    metadata = @connection.pool.internal_metadata
    metadata[:environment] = 'production'
    assert_includes reset(failure: true), 'Database environment'
    metadata.delete_all_entries
    assert_includes reset(failure: true), 'Database environment'
    assert_not_requested :post, 'https://api.github.com/graphql'
    assert_equal old, Dataset.current
  end

  test 'requires explicit reset enablement before contacting any provider' do
    ENV.delete('DOGFOOD_RESET_ENABLED')
    old = Dataset.create!(imported_at: 1.day.ago)
    assert_includes reset(failure: true), 'DOGFOOD_RESET_ENABLED=true'
    assert_not_requested :post, 'https://api.github.com/graphql'
    assert_equal old, Dataset.current
  end

  test 'the operator can verify ownership with access off and a normal release preserves work' do
    github(workroom: [issue(1)])
    shortcut
    configure_access(SecureRandom.hex(32), enabled: '0')
    reset
    dataset = Dataset.sole
    card = Card.where(closed_at: nil).sole
    card.update!(title: 'Local edit')

    output = capture_io do
      Rake::Task['workflows:sync_templates'].execute
      Rake::Task['dogfood:status'].execute
    end.join
    assert_includes output, "Current dataset #{dataset.id}"
    assert_includes output, 'Operator administers 2 of 2 imported organisations'
    assert_no_match(/operator@example|confidential|Local edit/, output)
    assert_equal 'Local edit', card.reload.title
    assert_requested :post, 'https://api.github.com/graphql', times: 7
  ensure
    Rails.application.config.x.access.policy = nil
  end

  test 'status refuses when an imported organisation is missing behind a duplicate name' do
    github(workroom: [issue(1)])
    shortcut
    configure_access(SecureRandom.hex(32), enabled: '0')
    reset
    names = Organisation.where(codaset: false, personal: false).pluck(:name).sort
    Organisation.find_by!(name: names.last).update!(name: names.first)

    output, error = capture_io do
      assert_raises(SystemExit) { Rake::Task['dogfood:status'].execute }
    end
    assert_includes output, 'Operator administers 1 of 2 imported organisations'
    assert_includes error, 'Check DOGFOOD_OPERATOR_EMAIL and ownership.'
  ensure
    Rails.application.config.x.access.policy = nil
  end

  test 'pending sign-in jobs from before the first import are discarded before deserialization' do
    github
    shortcut
    passcode = OneTimePasscode.create!(email_address: ENV.fetch('DOGFOOD_OPERATOR_EMAIL'),
                                       code_digest: 'stub', expires_at: 15.minutes.from_now)
    OneTimePasscodesMailer.sign_in(passcode, OneTimePasscode.encrypt_code('123456')).deliver_later
    assert_enqueued_jobs 1
    reset
    assert_no_difference 'ActionMailer::Base.deliveries.size' do
      perform_enqueued_jobs
    end
  end

  test 'interrupt after truncation restores access, queued mail and both locks' do
    github
    shortcut
    email = ENV.fetch('DOGFOOD_OPERATOR_EMAIL')
    user = User.create!(email_address: email)
    session = Session.create!(user:)
    old = Dataset.create!(imported_at: 1.day.ago)
    passcode = OneTimePasscode.create!(email_address: email, code_digest: 'stub',
                                       expires_at: 15.minutes.from_now)
    OneTimePasscodesMailer.sign_in(passcode, OneTimePasscode.encrypt_code('123456')).deliver_later

    assert_raises(Interrupt) { during_replacement { raise Interrupt } }
    assert_empty @directory.glob('dogfood-*')
    assert_equal old, Dataset.sole
    assert_equal session, Session.resume(session.id)
    assert_difference 'ActionMailer::Base.deliveries.size' do
      perform_enqueued_jobs
    end
    assert_includes another_session { reset }, 'Committed'
  end

  test 'only replacement closes private traffic and a committed reset retires the cookie' do
    github
    shortcut
    email = ENV.fetch('DOGFOOD_OPERATOR_EMAIL')
    Rails.application.config.x.access.policy = PrivateAccess.new(
      'PRIVATE_ACCESS' => '1', 'PRIVATE_ACCESS_EMAILS' => email
    )
    browser = ActionDispatch::Integration::Session.new(Rails.application)
    user = User.create!(email_address: email)
    browser.extend(SessionTestHelper).sign_in_as(user)
    client = ActionCable.server.remote_connections.where(current_user: user,
                                                         current_session: Current.session)
    browser.get '/cards'
    assert_equal 200, browser.response.status
    Current.reset
    disconnected = nil
    # A rolled-back reset leaves tabs connected, so they are only told to stop after commit.
    # Traffic stays drained until then, so no client can act on the old dataset meanwhile.
    disconnect = lambda do |*, payload|
      next if payload[:broadcasting] != "action_cable/#{client.connection_identifier}"

      disconnected = another_session do
        { committed: Dataset.exists?, drained: !Dogfood::Maintenance.with_access { it } }
      end
    end

    ActiveSupport::Notifications.subscribed(disconnect, 'broadcast.action_cable') do
      during_replacement do
        assert_nil disconnected
        visitor = ActionDispatch::Integration::Session.new(Rails.application)
        visitor.get '/'
        assert_equal 200, visitor.response.status
        assert_includes visitor.response.body, '<h1>Codaset</h1>'
        browser.get '/'
        assert_equal 503, browser.response.status
        assert_includes browser.response.body, 'Maintenance'
        browser.get '/cards'
        assert_equal 503, browser.response.status
        # A signed-out visitor learns nothing new: private URLs still don't exist.
        visitor.get '/cards'
        assert_equal 404, visitor.response.status
        visitor.get "/cards/#{SecureRandom.uuid}"
        assert_equal 404, visitor.response.status
        visitor.get '/session/new'
        assert_equal 503, visitor.response.status
        browser.post '/one_time_passcodes', params: { email_address: email }
        assert_equal 503, browser.response.status
        visitor.get '/api/v1/context'
        assert_api_response :service_unavailable, visitor
        assert visitor.response.parsed_body.dig('error', 'retryable')
      end
    end
    assert_broadcast_on("action_cable/#{client.connection_identifier}",
                        type: 'disconnect', reconnect: false)
    assert_equal({ committed: true, drained: true }, disconnected)
    browser.get '/cards'
    assert_equal 404, browser.response.status
  ensure
    Rails.application.config.x.access.policy = nil
  end

  test 'reset waits for an admitted sign-in request through enqueue' do
    github
    shortcut
    email = ENV.fetch('DOGFOOD_OPERATOR_EMAIL')
    Rails.application.config.x.access.policy = PrivateAccess.new(
      'PRIVATE_ACCESS' => '1', 'PRIVATE_ACCESS_EMAILS' => email
    )
    browser = ActionDispatch::Integration::Session.new(Rails.application)
    writer = @connection.select_value('SELECT pg_backend_pid()')
    operator = nil
    callback = lambda do |*|
      operator = start_session { reset }
      # Observe the actual wait, not just a slow fetch. No open application transaction
      # remains at enqueue, so ordinary table locks alone cannot protect this request.
      waiting = <<~SQL.squish
        SELECT pid FROM pg_locks WHERE NOT granted AND locktype = 'advisory'
                       AND #{writer} = ANY(pg_blocking_pids(pid))
      SQL
      Timeout.timeout(10) do
        while @connection.exec_query(waiting).empty?
          flunk 'Reset crossed an active request' if !operator.alive?
          sleep 0.01
        end
      end
    end
    ActiveSupport::Notifications.subscribed(callback, 'enqueue.active_job') do
      browser.post '/one_time_passcodes', params: { email_address: email }
    end
    assert_equal 302, browser.response.status
    assert_includes operator.value, 'Committed'
    assert_empty OneTimePasscode.all
  ensure
    operator&.join
    Rails.application.config.x.access.policy = nil
  end

  test 'a request that never finishes ends the drain at its deadline and releases every lock' do
    github
    shortcut
    old = Dataset.create!(imported_at: 1.day.ago)
    ENV['DOGFOOD_RESET_DRAIN_SECONDS'] = '0.5'
    admitted = Queue.new
    finish = Queue.new
    request = start_session do
      Dogfood::Maintenance.with_access { (admitted << it) && finish.pop }
    end
    assert admitted.pop

    output = reset(failure: true)
    assert_includes output, 'Active work did not finish within 0.5s'
    assert_includes output, 'current dataset retained'
    assert_not_includes output, 'Disconnecting live clients'
    assert_equal old, Dataset.sole
    # Traffic is admitted again while the hung request is still running.
    assert(another_session { Dogfood::Maintenance.with_access { it } })
    finish << true
    request.join
    ENV['DOGFOOD_RESET_DRAIN_SECONDS'] = '0'
    assert_includes reset(failure: true), 'DOGFOOD_RESET_DRAIN_SECONDS must be a positive number'
    ENV.delete('DOGFOOD_RESET_DRAIN_SECONDS')
    assert_includes another_session { reset }, 'Committed'
  ensure
    ENV.delete('DOGFOOD_RESET_DRAIN_SECONDS')
    finish&.<< true
  end

  # A deploy that overlaps a reset: the sync holds a template's row lock and then reads its
  # statuses, while TRUNCATE locks statuses before workflows. The drain must wait for the sync.
  # Paused at its lookup, the sync holds only sync!'s gate: SyncTemplate's must not queue behind
  # the waiting reset.
  { 'FOR NO KEY UPDATE' => 'holds its workflow', 'template_key' => 'is finding its template' }
    .each do |query, state|
    test "a template sync that #{state} is drained before truncation" do
      github
      shortcut
      reset
      locked = Queue.new
      proceed = Queue.new
      sync = start_session do
        pid = ApplicationRecord.lease_connection.select_value('SELECT pg_backend_pid()')
        thread = Thread.current
        pause = lambda do |*, payload|
          next if Thread.current != thread || payload[:sql].exclude?(query)

          locked << pid
          proceed.pop
        end
        ActiveSupport::Notifications.subscribed(pause, 'sql.active_record') do
          Workflow::Template.sync!([Workflow::Template.fetch(:team_kanban)])
        end
      end
      assert (syncing = locked.pop(timeout: 10)), 'The sync never locked its template'
      # A failed reset exits, which would end the test run with no report.
      operator = start_session do
        reset
      rescue SystemExit
        'Reset failed'
      end
      blocked = 'SELECT 1 FROM pg_locks WHERE NOT granted ' \
                "AND #{syncing} = ANY(pg_blocking_pids(pid))"
      Timeout.timeout(10) do
        sleep 0.01 while @connection.exec_query(blocked).empty? && operator.alive?
      end
      proceed << true
      # The reset captures output until it ends, so report the sync's outcome afterwards.
      Timeout.timeout(30) { sleep 0.01 while operator.alive? }

      assert_equal({ team_kanban: :unchanged }, sync.value)
      assert_includes operator.value, 'Committed'
    ensure
      proceed&.<< true
      operator&.join
    end
  end

  # A deploy that starts while the drain waits must find its template in the new dataset.
  test 'a template sync that starts during the drain finds the replacement template' do
    github
    shortcut
    reset
    admitted = Queue.new
    finish = Queue.new
    request = start_session do
      Dogfood::Maintenance.with_access { (admitted << it) && finish.pop }
    end
    assert admitted.pop
    # pg_locks spans the cluster, and parallel workers drain in their own databases. Wait for
    # these two backends by PID, or another worker's waiter lets the sync in before the reset.
    pids = Queue.new
    operator = start_session do
      pids << ApplicationRecord.lease_connection.select_value('SELECT pg_backend_pid()')
      reset
    rescue SystemExit
      'Reset failed'
    end
    wait_for_advisory_lock(pids.pop, operator)
    sync = start_session do
      pids << ApplicationRecord.lease_connection.select_value('SELECT pg_backend_pid()')
      Workflow::Template.sync!([Workflow::Template.fetch(:team_kanban)])
    end
    wait_for_advisory_lock(pids.pop, sync)
    finish << true
    request.join
    # The reset captures output until it ends, so report the sync's outcome afterwards.
    operator.join

    assert_equal({ team_kanban: :unchanged }, sync.value)
    assert_includes operator.value, 'Committed'
  ensure
    finish&.<< true
    operator&.join
  end

  # dogfood:validate's rehearsal holds access-share locks on the live tables until rollback and
  # then syncs templates through the maintenance gate. Paused between the two, a reset must not
  # take the gate and then wait in TRUNCATE for those table locks.
  test 'a validation rehearsal and a reset that overlap both finish' do
    github
    shortcut
    reset
    paused = Queue.new
    proceed = Queue.new
    validation = start_session do
      pid = ApplicationRecord.lease_connection.select_value('SELECT pg_backend_pid()')
      thread = Thread.current
      pause = lambda do |*, payload|
        next if Thread.current != thread || payload[:sql] != 'SET LOCAL search_path TO pg_temp'

        paused << pid
        proceed.pop
      end
      ActiveSupport::Notifications.subscribed(pause, 'sql.active_record') do
        Dogfood::Snapshot.new(output: StringIO.new).validate!
        'Validated'
      rescue Dogfood::Snapshot::Invalid => e
        e.message
      end
    end
    assert paused.pop(timeout: 10), 'The rehearsal never prepared its tables'
    # pg_locks spans the cluster: wait for this reset's own backend, whatever lock it waits on.
    pids = Queue.new
    operator = start_session do
      pids << ApplicationRecord.lease_connection.select_value('SELECT pg_backend_pid()')
      reset
    rescue SystemExit
      'Reset failed'
    end
    pid = pids.pop
    Timeout.timeout(10) do
      while @connection.exec_query("SELECT 1 FROM pg_locks WHERE NOT granted AND pid = #{pid}")
                       .empty?
        flunk "Backend #{pid} finished without waiting" if !operator.alive?
        Thread.pass
      end
    end
    proceed << true
    # The reset captures output until it ends, so report the validation's outcome afterwards.
    Timeout.timeout(30) { sleep 0.01 while operator.alive? }

    assert_equal 'Validated', validation.value
    assert_includes operator.value, 'Committed'
  ensure
    proceed&.<< true
    operator&.join
  end

  test 'refuses a second reset during fetch and releases the lock after failed preflight' do
    old = Dataset.create!(imported_at: 1.day.ago)
    stub_request(:post, 'https://api.github.com/graphql').to_return do
      another_session do
        assert_equal old, Dataset.current
        assert_raises(SystemExit) { Rake::Task['dogfood:reset'].execute }
      end
      { status: 401, body: 'confidential' }
    end
    output = reset(failure: true)
    assert_includes output, 'already running'
    assert_includes output, 'current dataset retained'
    assert_includes output, 'credentials'
    assert_requested :post, 'https://api.github.com/graphql', times: 1
    assert_equal old, Dataset.current
    ENV.delete('SHORTCUT_API_TOKEN')
    assert_includes another_session { reset(failure: true) }, 'SHORTCUT_API_TOKEN'
  end

  test 'two committed resets import fresh work, restore order and preserve credential history' do
    github(workroom: [issue(1), issue(2)])
    shortcut
    email = ENV.fetch('DOGFOOD_OPERATOR_EMAIL')
    # The configured token replaces an active one, which retires it.
    ApiCredential.configure!(Digest::SHA256.hexdigest('old'), email, revoked: false)
    token = SecureRandom.hex(32)
    access = PrivateAccess.new(ENV.to_h.merge('PRIVATE_ACCESS' => '1',
                                              'DOGFOOD_API_TOKEN' => token))
    access.apply!
    retired = ApiCredential.where.not(revoked_at: nil).sole

    output = reset
    assert_includes output, 'open: 2, closed: 1'
    assert_includes output, 'Sign in again'
    first = Dataset.sole
    assert_includes output, first.id
    cards = Card.where(closed_at: nil).in_board_order
    assert_equal [['Issue 2', 1], ['Issue 1', 2]], cards.pluck(:title, :board_position)
    assert_equal 0, Comment.sole.card.board_position
    actor = access.authenticate("Bearer #{token}")
    oauth = oauth_request_for(actor)
    assert_equal actor, Oauth::Grant.authenticate(oauth, '/api/v1').user
    Session.create!(user: actor)
    ApiMutation.create!(actor:, dataset: first, operation: 'edit', key: 'retry', fingerprint: 'old')
    OneTimePasscode.create!(email_address: email, code_digest: 'stub',
                            expires_at: 15.minutes.from_now)
    Card.create!(creator: actor, title: 'Local work', type: :bug)
    cards.first.update!(title: 'Local edit')
    old_ids = Card.ids
    old_comment = Comment.sole
    old_stream = Sync::Streams.for_record(old_comment.card_id)
    assert Sync::Stream.head(old_stream)[old_stream]
    Project.find_by!(name: 'Workroom').update!(name: 'Custom')

    github(workroom: [issue(2).merge(title: 'Changed upstream')])
    assert_includes reset, 'open: 1, closed: 1'
    assert_not_equal first, Dataset.sole
    assert_not_equal old_comment, Comment.sole
    assert_nil Sync::Stream.head(old_stream)[old_stream]
    new_stream = Sync::Streams.for_record(Comment.sole.card_id)
    assert Sync::Stream.head(new_stream)[new_stream]
    assert_empty old_ids & Card.ids
    assert_equal 'Changed upstream', Card.where(closed_at: nil).sole.title
    assert Project.exists?(name: 'Workroom')
    assert_empty Session.all
    assert_empty OneTimePasscode.all
    assert_empty ApiMutation.all
    assert_equal retired, ApiCredential.where.not(revoked_at: nil).sole
    assert_not_equal actor, access.authenticate("Bearer #{token}")
    assert_equal access.authenticate("Bearer #{token}"),
                 Oauth::Grant.authenticate(oauth, '/api/v1').user
    assert_equal email, access.authenticate("Bearer #{token}").email_address
    assert_requested :post, 'https://api.github.com/graphql', times: 14
    assert_requested :get, 'https://api.app.shortcut.com/api/v3/member', times: 2
  end

  def oauth_request_for(actor)
    client = Oauth.client(Oauth::CLI)
    request = ActionDispatch::TestRequest.create
    grant = Oauth::Grant.create!(email_address: actor.email_address, application: client,
                                 resource: "#{request.base_url}/api/v1", permissions: 'read')
    token = Doorkeeper::AccessToken.create!(application: client, resource_owner_id: grant.id,
                                            scopes: 'read', expires_in: 900,
                                            use_refresh_token: true)
    request.set_header('HTTP_AUTHORIZATION', "Bearer #{token.plaintext_token}")
    request
  end

  test 'restoring an address and replacing the operator cannot revive a revoked credential' do
    github
    shortcut
    token = SecureRandom.hex(32)
    configure_access(token)
    reset
    client = ActionDispatch::Integration::Session.new(Rails.application)
    headers = { 'Authorization' => "Bearer #{token}" }
    client.get('/api/v1/context', headers:)
    assert_api_response :ok, client
    configure_access(token, emails: '')
    configure_access(token)
    reset
    client.get('/api/v1/context', headers:)
    assert_api_response :unauthorized, client
  ensure
    Rails.application.config.x.access.policy = nil
  end

  test 'a retry survives rollback but cannot follow a reference into a replacement dataset' do
    github(workroom: [issue(1)])
    shortcut
    token = SecureRandom.hex(32)
    configure_access(token)
    reset
    @api = ActionDispatch::Integration::Session.new(Rails.application)
    @headers = { 'Authorization' => "Bearer #{token}" }
    old = context
    original = resolve_issue
    headers = @headers.merge('Idempotency-Key' => SecureRandom.uuid)
    body = { dataset_id: old.fetch('dataset_id'), originals: { title: original.fetch('title') },
             changes: { title: 'Local edit' } }
    path = "/api/v1/cards/#{original.fetch('id')}"
    @api.patch path, params: body, headers:, as: :json
    receipt = assert_api_response(:ok, @api)

    assert_raises(Interrupt) do
      during_replacement do
        @api.patch path, params: body, headers:, as: :json
        error = assert_api_response(:service_unavailable, @api).fetch('error')
        assert_equal 'unavailable', error.fetch('code')
        assert error.fetch('retryable')
        raise Interrupt
      end
    end
    assert_equal old, context
    @api.patch path, params: body, headers:, as: :json
    assert_equal receipt, assert_api_response(:ok, @api)

    github(workroom: [issue(1).merge(title: 'New title')])
    reset
    @api.patch path, params: body, headers:, as: :json
    assert_equal 'stale_dataset', assert_api_response(:conflict, @api).dig('error', 'code')
    current = context
    assert_not_equal old.dig('user', 'id'), current.dig('user', 'id')
    assert_equal ENV.fetch('DOGFOOD_OPERATOR_EMAIL'), current.dig('user', 'name')
    replacement = resolve_issue
    assert_not_equal original.fetch('id'), replacement.fetch('id')
    assert_equal 'New title', replacement.fetch('title')
    @api.get path, headers: @headers
    assert_api_response :not_found, @api
    path = "/api/v1/cards/#{replacement.fetch('id')}"
    body[:originals] = { title: replacement.fetch('title') }
    @api.patch path, params: body, headers: headers.merge('Idempotency-Key' => SecureRandom.uuid),
                     as: :json
    error = assert_api_response(:conflict, @api).fetch('error')
    assert_equal 'stale_dataset', error.fetch('code')
    assert_not error.fetch('retryable')
    body[:dataset_id] = current.fetch('dataset_id')
    @api.patch path, params: body, headers:, as: :json
    assert_equal 'stale_dataset', assert_api_response(:conflict, @api).dig('error', 'code')
    @api.patch path, params: body, headers: headers.merge('Idempotency-Key' => SecureRandom.uuid),
                     as: :json
    assert_equal 'Local edit', assert_api_response(:ok, @api).dig('data', 'title')
  ensure
    Rails.application.config.x.access.policy = nil
  end

  test 'a failure loading discussion rolls back all changes and allows another reset' do
    github
    shortcut
    old = Dataset.create!(imported_at: 1.day.ago)
    user = User.create!(email_address: 'local@example.org')
    session = Session.create!(user:)
    client = ActionCable.server.remote_connections.where(current_user: user,
                                                         current_session: session)
    card = Card.create!(creator: user, title: 'Local work', type: :bug)
    stream = Sync::Streams.for_record(card.id)
    heads = Sync::Stream.head(stream)
    # Only the destination has this fault. The rehearsal loads identical records successfully.
    @connection.execute(<<~SQL.squish)
      CREATE FUNCTION reject_comment() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        RAISE EXCEPTION 'confidential: %', NEW.body;
      END;
      $$;
      CREATE TRIGGER reject_comment BEFORE INSERT ON comments
        FOR EACH ROW EXECUTE FUNCTION reject_comment();
    SQL

    output = reset(failure: true)
    assert_includes output, 'Verified 9 sources'
    assert_includes output, 'Loading: harley_therapy_engineering failed'
    assert_includes output, 'rolled back'
    assert_includes output, 'rerun'
    assert_not_includes output, 'Committed'
    assert_equal old, Dataset.sole
    assert_equal card, Card.sole
    assert_equal heads, Sync::Stream.head(stream)
    assert_equal session, Session.resume(session.id)
    assert_no_broadcasts("action_cable/#{client.connection_identifier}")
    @connection.execute('DROP TRIGGER reject_comment ON comments')
    assert_includes another_session { reset }, 'Committed'
  end

  test 'a destination that silently changes source identity fails verification before commit' do
    github
    shortcut
    old = Dataset.create!(imported_at: 1.day.ago)
    @connection.execute(<<~SQL.squish)
      CREATE RULE omit AS ON INSERT TO comments
        DO ALSO UPDATE card_sources SET external_id = 'different' WHERE card_id = NEW.card_id
    SQL
    output = reset(failure: true)
    assert_includes output, 'Verifying imported records failed'
    assert_includes output, 'rolled back'
    assert_equal old, Dataset.sole
  end

  test 'a sync store that is down after commit still disconnects live clients and says so' do
    github
    shortcut
    user = User.create!(email_address: 'local@example.org')
    session = Session.create!(user:)
    client = ActionCable.server.remote_connections.where(current_user: user,
                                                         current_session: session)
    original = Sync::Store.current
    Sync::Store.instance_variable_set(
      :@current, Sync::Store::Redis.new(url: 'redis://127.0.0.1:6399/0', pool_size: 1)
    )

    output = nil
    assert_error_reported(Redis::CannotConnectError) { output = reset(failure: true) }
    assert_includes output, 'Clearing live sync state failed'
    assert_includes output, "replacement committed as dataset #{Dataset.sole.id}"
    assert_broadcast_on("action_cable/#{client.connection_identifier}",
                        type: 'disconnect', reconnect: false)
    assert_empty Session.all
  ensure
    Sync::Store.instance_variable_set(:@current, original) if original
  end

  # Action Cable shares REDIS_URL, so a Redis outage fails the disconnects too. A publish can
  # also fail on its own, after the sync store has been cleared.
  { 'with redis down' => true, 'when only a disconnect publish fails' => false }
    .each do |state, redis_down|
    test "#{state} a committed reset tries every disconnect and warns against a rerun" do
      github
      shortcut
      clients = Array.new(3) do |index|
        user = User.create!(email_address: "local#{index}@example.org")
        session = Session.create!(user:)
        [session.id, ActionCable.server.remote_connections.where(current_user: user,
                                                                 current_session: session)]
      end.to_h
      store = Sync::Store.current
      if redis_down
        Sync::Store.instance_variable_set(
          :@current, Sync::Store::Redis.new(url: 'redis://127.0.0.1:6399/0', pool_size: 1)
        )
      end
      # Fail the publish itself, beneath Session#disconnect_clients and its own rescue.
      channels = clients.to_h { |id, client| ["action_cable/#{client.connection_identifier}", id] }
      pubsub = ActionCable.server.pubsub
      broadcast = pubsub.method(:broadcast)
      failed = nil
      pubsub.define_singleton_method(:broadcast) do |channel, payload|
        if !failed && channels.key?(channel)
          failed = channels.fetch(channel)
          raise Redis::CannotConnectError, 'confidential cable failure'
        end
        broadcast.call(channel, payload)
      end

      output = nil
      assert_error_reported(Redis::CannotConnectError) { output = reset(failure: true) }
      assert_includes output, "replacement committed as dataset #{Dataset.sole.id}"
      assert_includes output, "Don't rerun the reset; follow Recovery in docs/dogfooding.md"
      assert_not_includes output, 'before you rerun'
      assert_includes output, '1 of 3 live-client disconnects failed'
      assert_equal redis_down, output.include?('Clearing live sync state failed')
      assert_equal 2, clients.except(failed).size
      clients.except(failed).each_value do |client|
        assert_broadcast_on("action_cable/#{client.connection_identifier}",
                            type: 'disconnect', reconnect: false)
      end
    ensure
      pubsub.singleton_class.remove_method(:broadcast) if broadcast
      Sync::Store.instance_variable_set(:@current, store) if store
    end
  end

  test 'a board position that cannot be restored rolls back the replacement' do
    github(workroom: [issue(1)])
    shortcut
    old = Dataset.create!(imported_at: 1.day.ago)
    @connection.execute(<<~SQL.squish)
      CREATE FUNCTION discard_position() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        NEW.board_position := 0;
        RETURN NEW;
      END;
      $$;
      CREATE TRIGGER discard_position BEFORE UPDATE OF board_position ON cards
        FOR EACH ROW EXECUTE FUNCTION discard_position();
    SQL
    output = reset(failure: true)
    assert_includes output, 'Restoring board positions failed'
    assert_includes output, 'rolled back'
    assert_equal old, Dataset.sole
  end

  private

    def configure_access(token, emails: ENV.fetch('PRIVATE_ACCESS_EMAILS'), enabled: '1')
      policy = PrivateAccess.new(ENV.to_h.merge('PRIVATE_ACCESS' => enabled,
                                                'PRIVATE_ACCESS_EMAILS' => emails,
                                                'DOGFOOD_API_TOKEN' => token))
      Rails.application.config.x.access.policy = policy
      policy.apply!
    end

    def context
      @api.get '/api/v1/context', headers: @headers
      assert_api_response(:ok, @api)
    end

    def resolve_issue
      @api.get '/api/v1/cards/resolve', params: { ref: 'joelmoss/workroom#1' }, headers: @headers
      assert_api_response(:ok, @api).fetch('data').sole
    end

    def during_replacement(&)
      observed = false
      callback = lambda do |*, payload|
        next if !payload[:sql].start_with?('TRUNCATE TABLE')

        observed = true
        another_session do
          ApplicationRecord.lease_connection.execute("SET lock_timeout = '1s'")
          yield
        ensure
          ApplicationRecord.lease_connection.execute('RESET lock_timeout')
        end
      end
      ActiveSupport::Notifications.subscribed(callback, 'sql.active_record') { reset }
      assert observed
    end

    # Until the backend waits on an advisory lock. A thread that ends first fails the test.
    def wait_for_advisory_lock(pid, thread)
      waiting = "SELECT 1 FROM pg_locks WHERE NOT granted AND locktype = 'advisory' " \
                "AND pid = #{pid}"
      Timeout.timeout(10) do
        while @connection.exec_query(waiting).empty?
          flunk "Backend #{pid} finished without waiting" if !thread.alive?
          Thread.pass
        end
      end
    end

    def another_session(&) = start_session(&).value

    def start_session
      Thread.new do
        ApplicationRecord.with_connection do |connection|
          previous = connection.schema_search_path
          connection.schema_search_path = @schema
          yield
        ensure
          connection.schema_search_path = previous
        end
      end
    end

    def issue(number)
      empty = { totalCount: 0, nodes: [], pageInfo: { hasNextPage: false } }
      {
        __typename: 'Issue', number:, url: "https://github.com/joelmoss/workroom/issues/#{number}",
        title: "Issue #{number}", body: 'confidential', state: 'OPEN', stateReason: nil,
        createdAt: "2026-01-0#{number}T00:00:00Z", updatedAt: '2026-01-03T00:00:00Z', closedAt: nil,
        author: { __typename: 'User', login: 'octo' }, assignedActors: empty, labels: empty,
        comments: empty, parent: nil, milestone: nil, subIssues: empty, blocking: empty,
        blockedBy: empty
      }
    end

    def reset(failure: false)
      task = Rake::Task['dogfood:reset']
      task.reenable
      output = capture_io do
        if failure
          error = assert_raises(SystemExit) { task.invoke }
          assert_equal 1, error.status
        else
          task.invoke
        end
      end.join
      assert_empty @directory.glob('dogfood-*')
      assert_no_match(/synthetic|confidential|operator@example/, output)
      output
    end
end
