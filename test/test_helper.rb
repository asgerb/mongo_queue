ENV["RAILS_ENV"] = "test"

require_relative "../test/dummy/config/environment"
require "rails/test_help"
require "minitest/autorun"

MongoQueue::Job.create_indexes

class ActiveSupport::TestCase
  setup do
    MongoQueue::Job.delete_all
    ApplicationJob::PERFORMED.clear
  end

  # Sets MongoQueue options for the duration of the block.
  def with_config(**options)
    previous = options.keys.to_h { |key| [key, MongoQueue.config.public_send(key)] }
    options.each { |key, value| MongoQueue.config.public_send(:"#{key}=", value) }
    yield
  ensure
    previous.each { |key, value| MongoQueue.config.public_send(:"#{key}=", value) }
  end
end
