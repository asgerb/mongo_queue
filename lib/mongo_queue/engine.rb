module MongoQueue
  class Engine < ::Rails::Engine
    isolate_namespace MongoQueue

    # Lets the host application set options as +config.mongo_queue.threads = 2+.
    config.mongo_queue = MongoQueue.config
  end
end
