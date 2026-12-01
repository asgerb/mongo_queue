require "mongoid"
require "active_job"

require "mongo_queue/version"
require "mongo_queue/configuration"

##
# A MongoDB-backed Active Job backend: jobs are documents in one collection
# (MongoQueue::Job), claimed atomically by worker processes (MongoQueue::Worker).
module MongoQueue
  class << self
    # @return [MongoQueue::Configuration]
    def config
      @config ||= Configuration.new
    end

    def configure
      yield config
    end
  end
end

require "mongo_queue/worker"
require "mongo_queue/engine"
require "active_job/queue_adapters/mongo_queue_adapter"
