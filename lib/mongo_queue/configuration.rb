module MongoQueue
  ##
  # Options of the queue, set in the host application through
  # +config.mongo_queue+ or MongoQueue.configure.
  class Configuration
    # Where the jobs are stored, as passed to Mongoid's +store_in+, for example
    # +{client: :queue}+. Read when MongoQueue::Job is loaded.
    attr_accessor :store_in

    # Names of the queues a worker takes jobs from; +["*"]+ is all queues.
    attr_accessor :queues

    # Number of jobs a worker runs at the same time.
    attr_accessor :threads

    # Seconds a worker waits before it looks for jobs again when it found none.
    attr_accessor :polling_interval

    # Seconds a claimed job stays reserved for its worker. The worker renews
    # the lease every +heartbeat_interval+ while it runs the job; when the
    # worker dies the lease runs out and another worker takes the job.
    attr_accessor :lease_duration

    # Seconds between lease renewals. Keep well below +lease_duration+.
    attr_accessor :heartbeat_interval

    # How often a job may be claimed without finishing before it is marked as
    # failed. Stops a job that kills its worker from running forever.
    attr_accessor :max_claims

    # Seconds a stopping worker gives its running jobs to finish. Jobs still
    # running after that are released for another worker.
    attr_accessor :shutdown_timeout

    # Keep finished jobs (for +clear_finished_jobs_after+ seconds) instead of
    # deleting them when they finish.
    attr_accessor :preserve_finished_jobs

    # Seconds after which a preserved finished job is removed by a TTL index.
    # Changing it needs the index to be recreated.
    attr_accessor :clear_finished_jobs_after

    # Silence the logger while polling for jobs.
    attr_accessor :silence_polling

    def initialize
      @store_in = {}
      @queues = ENV.fetch("MONGO_QUEUE_QUEUES", "*").split(",").map(&:strip)
      @threads = ENV.fetch("MONGO_QUEUE_THREADS", 3).to_i
      @polling_interval = 1
      @lease_duration = 300
      @heartbeat_interval = 60
      @max_claims = 3
      @shutdown_timeout = 25
      @preserve_finished_jobs = false
      @clear_finished_jobs_after = 86_400
      @silence_polling = true
    end
  end
end
