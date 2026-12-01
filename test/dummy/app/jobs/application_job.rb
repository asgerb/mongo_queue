class ApplicationJob < ActiveJob::Base
  # Values the test jobs performed with, in order of completion.
  PERFORMED = Concurrent::Array.new
end
