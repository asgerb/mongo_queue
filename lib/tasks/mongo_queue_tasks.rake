namespace :mongo_queue do
  desc "Start a worker that runs the jobs in the MongoDB queue (MONGO_QUEUE_QUEUES, MONGO_QUEUE_THREADS)"
  task start: :environment do
    # Idempotent, and saves the host application a deploy step.
    MongoQueue::Job.create_indexes
    MongoQueue::Worker.run
  end
end
