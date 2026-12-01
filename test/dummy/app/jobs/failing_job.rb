class FailingJob < ApplicationJob
  def perform
    raise ArgumentError, "boom"
  end
end
