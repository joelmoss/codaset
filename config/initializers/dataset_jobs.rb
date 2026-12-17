# frozen_string_literal: true

# Mail delivery jobs don't inherit ApplicationJob. Stamp the envelope, not the arguments:
# Active Job resolves Global IDs before perform callbacks. A worker waits for the outcome
# so rollback can resume delivery. Never re-stamp a retry against a newer dataset.
module DatasetJobs
  def serialize
    @dataset_id = Dataset.current&.id if !defined?(@dataset_id)
    super.merge('dataset_id' => @dataset_id)
  end

  def deserialize(data)
    @dataset_id = data['dataset_id']
    super
  end

  def perform_now
    Dogfood::Maintenance.with_access(wait: true) do
      super if !defined?(@dataset_id) || @dataset_id == Dataset.current&.id
    end
  end
end

ActiveSupport.on_load(:active_job) { prepend DatasetJobs }
