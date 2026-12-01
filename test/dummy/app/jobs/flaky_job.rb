class FlakyJob < ApplicationJob
  retry_on ArgumentError, wait: 0, attempts: 3

  def perform(value)
    raise ArgumentError, "not yet" if executions < 3
    PERFORMED << value
  end
end
