# MongoQueue

A MongoDB-backed Active Job backend for Rails applications that use Mongoid: an
Active Job queue adapter and a worker, with the jobs kept in one MongoDB
collection. Background jobs without Redis or a SQL database.

A sibling of [MongoCable](https://github.com/asgerb/mongo_cable).

## Installation

Add the gem and use it as the Active Job adapter:

```ruby
# Gemfile
gem "mongo_queue"

# config/environments/production.rb
config.active_job.queue_adapter = :mongo_queue
```

Create the indexes (the worker also does this when it starts):

```bash
bin/rails db:mongoid:create_indexes
```

Run a worker next to the web server, as its own process or container:

```bash
bin/rails mongo_queue:start
```

The worker stops on `INT` or `TERM`. It lets running jobs finish for
`shutdown_timeout` seconds and puts the rest back in the queue.

## Configuration

```ruby
# config/application.rb or an environment file
config.mongo_queue.threads = 3                    # jobs run at the same time (MONGO_QUEUE_THREADS)
config.mongo_queue.queues = ["*"]                 # queues to work, "*" is all (MONGO_QUEUE_QUEUES=pdf,mail)
config.mongo_queue.polling_interval = 1           # seconds between polls of an empty queue
config.mongo_queue.lease_duration = 300           # seconds a claimed job is reserved
config.mongo_queue.heartbeat_interval = 60        # seconds between lease renewals
config.mongo_queue.max_claims = 3                 # claims without finishing before a job is failed
config.mongo_queue.shutdown_timeout = 25          # seconds running jobs get when the worker stops
config.mongo_queue.preserve_finished_jobs = false # keep finished jobs instead of deleting them
config.mongo_queue.clear_finished_jobs_after = 86_400
config.mongo_queue.store_in = {client: :queue}    # passed to Mongoid's store_in
config.mongo_queue.silence_polling = true
```

Jobs are stored in the `mongo_queue_jobs` collection of the default client
unless `store_in` says otherwise.

## How it works

Each job is a `MongoQueue::Job` document. Its `run_at` field decides when it
can be claimed:

- A new job has `run_at` now; `set(wait:)` puts it in the future.
- A worker claims the next job with one atomic `findOneAndUpdate` (lowest
  priority number first, then oldest), which sets `claimed_by` and moves
  `run_at` to the end of a lease. No two workers get the same job.
- While the job runs, the worker renews the lease. If the worker dies, the
  lease runs out and another worker claims the job again.
- A finished job is deleted. A job that raises is kept with `failed_at` and the
  error, out of the queue.

So jobs run **at least once**: a job whose worker was killed runs again, from
the start. A job claimed `max_claims` times without finishing is marked as
failed with `MongoQueue::ClaimsExceeded`.

Retries are Active Job's: `retry_on` enqueues a new job. Jobs that raise
without one stay failed until they are retried or removed:

```ruby
MongoQueue::Job.failed.each(&:retry!)
MongoQueue::Job.failed.delete_all
MongoQueue::Job.ready.count      # waiting for a worker
MongoQueue::Job.scheduled.count  # set to run later
MongoQueue::Job.claimed.count    # running
```

## Not included

Recurring jobs, concurrency limits per job, pausing queues and a dashboard.

## Development

Tests need MongoDB on `localhost:27017` (or `MONGODB_URL`):

```bash
bin/test
```

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
