# frozen_string_literal: true

require 'json_schemer'

module ApiTestHelper
  extend ActiveSupport::Concern

  included do
    setup do
      @previous = PrivateAccess.current
      @operator = users(:one)
      @token = SecureRandom.hex(32)
      @dataset = Dataset.create!(imported_at: Time.utc(2026, 12, 1))
      configure
    end

    teardown { Rails.application.config.x.access.policy = @previous }
  end

  def headers = { 'Authorization' => "Bearer #{@token}" }

  def configure(**changes)
    env = { 'PRIVATE_ACCESS' => '1', 'PRIVATE_ACCESS_EMAILS' => @operator.email_address,
            'DOGFOOD_OPERATOR_EMAIL' => @operator.email_address, 'DOGFOOD_API_TOKEN' => @token }
    Rails.application.config.x.access.policy = PrivateAccess.new(env.merge(changes))
    PrivateAccess.current.apply!
  end

  def self.spec = @spec ||= YAML.safe_load_file(Rails.root.join('docs/openapi/v1.yml'))
  def self.contract = @contract ||= JSONSchemer.openapi(spec)

  module Contract
    def assert_api_response(status, client = self)
      request = client.request
      response = client.response
      assert_equal Rack::Utils.status_code(status), response.status
      assert_equal 'application/json', response.media_type
      path = request.route_uri_pattern.delete_suffix('(.:format)').gsub(/:(\w+)/, '{\1}')
      spec = ApiTestHelper.spec
      operation = spec.fetch('paths').fetch(path).fetch(request.request_method.downcase)
      definition = operation.fetch('responses').fetch(response.status.to_s)
      if definition.key?('$ref')
        definition = spec.dig(*definition.fetch('$ref').delete_prefix('#/').split('/'))
      end
      schema = definition.fetch('content').fetch('application/json').fetch('schema')
      validator = ApiTestHelper.contract.ref(schema.fetch('$ref'))
      assert_empty(validator.validate(response.parsed_body).map { it.fetch('error') })
      response.parsed_body
    end
  end

  include Contract
end
