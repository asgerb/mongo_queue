class SlowJob < ApplicationJob
  def perform(seconds)
    sleep seconds
    PERFORMED << seconds
  end
end
