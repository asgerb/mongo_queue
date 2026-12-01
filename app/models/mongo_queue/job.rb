module MongoQueue
  ##
  # A job in the queue.
  #
  # +run_at+ carries the whole state machine: a job can be claimed once
  # +run_at+ has passed. That covers jobs that are ready, jobs scheduled for
  # later, and claimed jobs, whose +run_at+ is pushed forward to the end of
  # their lease (and so become claimable again if their worker dies). Failed
  # and finished jobs have no +run_at+.
  class Job
    include Mongoid::Document
    include Mongoid::Timestamps::Created

    store_in(collection: "mongo_queue_jobs", **MongoQueue.config.store_in.to_h.symbolize_keys)

    field :queue_name, type: String
    field :priority, type: Integer, default: 0
    field :job_class, type: String
    field :active_job_id, type: String
    # The job as serialized by Active Job, as JSON. Kept as a string because
    # argument hashes may have keys MongoDB does not accept as field names.
    field :serialized_job, type: String
    field :run_at, type: Time
    field :claimed_by, type: String
    field :claimed_at, type: Time
    field :claims, type: Integer, default: 0
    field :finished_at, type: Time
    field :failed_at, type: Time
    field :error, type: Hash

    index({queue_name: 1, priority: 1, run_at: 1})
    index({priority: 1, run_at: 1})
    index({claimed_by: 1}, {sparse: true})
    index({failed_at: 1}, {sparse: true})
    index({finished_at: 1}, {expire_after_seconds: MongoQueue.config.clear_finished_jobs_after.to_i})

    # Jobs that can be claimed at +now+.
    scope :claimable, ->(now = Time.current) { where(:run_at.lte => now) }
    # Jobs waiting for a worker.
    scope :ready, ->(now = Time.current) { claimable(now).where(claimed_by: nil) }
    scope :scheduled, ->(now = Time.current) { where(:run_at.gt => now, :claimed_by => nil) }
    scope :claimed, -> { where(:claimed_by.ne => nil) }
    scope :failed, -> { where(:failed_at.ne => nil) }
    scope :finished, -> { where(:finished_at.ne => nil) }
    scope :in_queues, ->(queues) {
      queues = Array(queues).map(&:to_s)
      (queues.empty? || queues.include?("*")) ? all : where(:queue_name.in => queues)
    }

    class << self
      # Stores +active_job+ to run at +run_at+ (now if nil).
      #
      # @return [MongoQueue::Job]
      def enqueue(active_job, run_at: nil)
        create!(attributes_for(active_job, run_at))
      end

      # Stores +active_jobs+ with a single insert.
      #
      # @return [Array<MongoQueue::Job>]
      def enqueue_all(active_jobs)
        records = active_jobs.map { |job| new(attributes_for(job, job.scheduled_at)) }
        collection.insert_many(records.map(&:as_document)) if records.any?
        records
      end

      # Claims the next job for the worker +process_id+: the claimable job with
      # the lowest priority number, then the earliest +run_at+. The claim is one
      # atomic update, so no two workers get the same job.
      #
      # A job that was already claimed +max_claims+ times is marked as failed
      # instead of being handed out again.
      #
      # @return [MongoQueue::Job, nil]
      def claim(process_id:, queues: ["*"], lease: MongoQueue.config.lease_duration, now: Time.current)
        loop do
          job = claimable(now)
            .in_queues(queues)
            .order_by(priority: :asc, run_at: :asc, _id: :asc)
            .find_one_and_update(
              {
                "$set" => {"claimed_by" => process_id, "claimed_at" => now.utc, "run_at" => (now + lease).utc},
                "$inc" => {"claims" => 1}
              },
              return_document: :after
            )
          return job if job.nil? || job.claims <= MongoQueue.config.max_claims

          job.failed!(ClaimsExceeded.new("claimed #{job.claims - 1} times without finishing"))
        end
      end

      # Renews the lease of the jobs +process_id+ is running.
      def extend_leases(process_id, lease: MongoQueue.config.lease_duration, now: Time.current)
        collection.update_many(
          {"claimed_by" => process_id},
          {"$set" => {"run_at" => (now + lease).utc}}
        )
      end

      # Gives the jobs claimed by +process_id+ back to the queue, for a worker
      # that stops before its jobs finished.
      #
      # @return [Integer] number of jobs released
      def release(process_id, now: Time.current)
        collection.update_many(
          {"claimed_by" => process_id},
          {
            "$set" => {"run_at" => now.utc},
            "$unset" => {"claimed_by" => true, "claimed_at" => true},
            "$inc" => {"claims" => -1}
          }
        ).modified_count
      end

      private

      def attributes_for(active_job, run_at)
        {
          queue_name: active_job.queue_name,
          priority: active_job.priority || 0,
          job_class: active_job.class.name,
          active_job_id: active_job.job_id,
          serialized_job: JSON.generate(active_job.serialize),
          run_at: run_at || Time.current
        }
      end
    end

    # @return [Hash] the job as Active Job serialized it
    def job_data
      JSON.parse(serialized_job)
    end

    # Runs the job through Active Job. Raises what the job raises, unless
    # Active Job handled it (+retry_on+, +discard_on+).
    def perform
      ActiveJob::Base.execute(job_data)
    end

    # Removes the finished job, or keeps it marked as finished
    # (+preserve_finished_jobs+).
    def finished!
      if MongoQueue.config.preserve_finished_jobs
        transition("$set" => {"finished_at" => Time.current.utc})
      else
        self.class.where(id: id).delete
      end
    end

    # Takes the job out of the queue and records +error+. It stays until it is
    # retried (#retry!) or deleted.
    def failed!(error)
      transition(
        "$set" => {
          "failed_at" => Time.current.utc,
          "error" => {
            "class" => error.class.name,
            "message" => error.message,
            "backtrace" => Array(error.backtrace).first(50)
          }
        }
      )
    end

    # Puts a failed job back in the queue.
    def retry!
      self.class.collection.update_one(
        {"_id" => id},
        {
          "$set" => {"run_at" => Time.current.utc, "claims" => 0},
          "$unset" => {"failed_at" => true, "error" => true, "claimed_by" => true, "claimed_at" => true}
        }
      )
      reload
    end

    def failed?
      failed_at.present?
    end

    def finished?
      finished_at.present?
    end

    def claimed?
      claimed_by.present?
    end

    private

    # Ends a claim: applies +update+ and clears the fields that make the job
    # claimable or claimed.
    def transition(update)
      update = update.merge("$unset" => {"run_at" => true, "claimed_by" => true, "claimed_at" => true})
      self.class.collection.update_one({"_id" => id}, update)
      reload
    end
  end

  # Recorded on a job that was claimed too often without finishing, which
  # points at workers dying while running it.
  class ClaimsExceeded < StandardError; end
end
