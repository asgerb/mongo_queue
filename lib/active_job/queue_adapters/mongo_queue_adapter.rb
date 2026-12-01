require "active_job/queue_adapters/abstract_adapter"

module ActiveJob
  module QueueAdapters
    ##
    # Active Job adapter that stores jobs in MongoDB (MongoQueue::Job).
    #
    #   config.active_job.queue_adapter = :mongo_queue
    class MongoQueueAdapter < AbstractAdapter
      def enqueue(job)
        enqueue_at(job, nil)
      end

      # @param [Numeric, nil] timestamp epoch seconds the job should run at
      def enqueue_at(job, timestamp)
        record = ::MongoQueue::Job.enqueue(job, run_at: timestamp && Time.at(timestamp))
        job.provider_job_id = record.id.to_s
        record
      end

      # Enqueues +jobs+ with one insert (+ActiveJob.perform_all_later+).
      #
      # @return [Integer] number of jobs enqueued
      def enqueue_all(jobs)
        records = ::MongoQueue::Job.enqueue_all(jobs)
        jobs.zip(records) do |job, record|
          job.provider_job_id = record.id.to_s
          job.successfully_enqueued = true
        end
        records.size
      end
    end
  end
end
