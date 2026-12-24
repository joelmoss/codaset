# frozen_string_literal: true

require 'test_helper'

# Real connections, so that the project's lock is what keeps two cards from taking one number.
class CardNumberConcurrencyTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  setup { @project = Project.create!(name: 'Racing', organisation: organisations(:acme)) }

  teardown do
    Card.where(project: @project).find_each(&:destroy!)
    CardNumber.where(project_id: @project.id).delete_all
    ProjectCode.where(project_id: @project.id).delete_all
    @project.reload.destroy!
  end

  test 'cards created at once each have their own number' do
    ready = Concurrent::CyclicBarrier.new(4)
    threads = Array.new(4) do
      Thread.new do
        ApplicationRecord.connection_pool.with_connection do
          ready.wait
          Array.new(5) do
            Card.create!(title: 'Card', type: :chore, creator: User.find(users(:one).id),
                         organisation: Organisation.find(@project.organisation_id),
                         project: Project.find(@project.id))
          end
        end
      end
    end
    threads.each(&:join)

    assert_equal (1..20).to_a, CardNumber.where(project_id: @project.id).pluck(:number).sort
  end
end
