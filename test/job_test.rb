require "test_helper"

class MongoQueue::JobTest < ActiveSupport::TestCase
  Job = MongoQueue::Job

  test "perform_later stores a ready job and sets the provider job id" do
    job = RecordJob.perform_later("a")
    record = Job.find(job.provider_job_id)

    assert_equal "RecordJob", record.job_class
    assert_equal "default", record.queue_name
    assert_equal job.job_id, record.active_job_id
    assert_equal ["a"], record.job_data["arguments"]
    assert_equal 1, Job.ready.count
  end

  test "a job set to wait is scheduled and not claimable until its time" do
    RecordJob.set(wait: 10.minutes).perform_later("a")

    assert_equal 1, Job.scheduled.count
    assert_nil Job.claim(process_id: "w1")
    assert Job.claim(process_id: "w1", now: 11.minutes.from_now)
  end

  test "perform_all_later stores all jobs with one insert" do
    jobs = [RecordJob.new("a"), RecordJob.new("b").set(wait: 1.hour)]
    ActiveJob.perform_all_later(jobs)

    assert_equal 1, Job.ready.count
    assert_equal 1, Job.scheduled.count
    assert jobs.all?(&:successfully_enqueued?)
    assert jobs.all?(&:provider_job_id)
  end

  test "arguments with keys MongoDB rejects as field names survive" do
    RecordJob.perform_later({"$set" => 1, "a.b" => 2})

    assert_equal 1, Job.first.job_data["arguments"].first["$set"]
  end

  test "claim takes the lowest priority number first, then the oldest" do
    RecordJob.perform_later("first")
    RecordJob.perform_later("second")
    RecordJob.set(priority: -1).perform_later("urgent")

    order = 3.times.map { Job.claim(process_id: "w1").job_data["arguments"].first }

    assert_equal %w[urgent first second], order
    assert_nil Job.claim(process_id: "w1")
  end

  test "claim only takes jobs of the given queues" do
    RecordJob.set(queue: "mail").perform_later("a")

    assert_nil Job.claim(process_id: "w1", queues: ["pdf"])
    assert Job.claim(process_id: "w1", queues: ["pdf", "mail"])
  end

  test "a claimed job is reserved until its lease runs out" do
    RecordJob.perform_later("a")
    job = Job.claim(process_id: "w1", lease: 60)

    assert job.claimed?
    assert_equal 1, job.claims
    assert_nil Job.claim(process_id: "w2")

    taken_over = Job.claim(process_id: "w2", now: 61.seconds.from_now)
    assert_equal "w2", taken_over.claimed_by
    assert_equal 2, taken_over.claims
  end

  test "extend_leases keeps a running job reserved" do
    RecordJob.perform_later("a")
    Job.claim(process_id: "w1", lease: 60)
    Job.extend_leases("w1", lease: 60, now: 50.seconds.from_now)

    assert_nil Job.claim(process_id: "w2", now: 61.seconds.from_now)
  end

  test "a job claimed more than max_claims times is failed" do
    RecordJob.perform_later("a")
    with_config(max_claims: 2) do
      2.times { |i| assert Job.claim(process_id: "w1", lease: 60, now: (i * 2).minutes.from_now) }

      assert_nil Job.claim(process_id: "w1", now: 10.minutes.from_now)
    end

    job = Job.first
    assert job.failed?
    assert_equal "MongoQueue::ClaimsExceeded", job.error["class"]
  end

  test "release gives a worker's jobs back without counting the claim" do
    RecordJob.perform_later("a")
    Job.claim(process_id: "w1")

    assert_equal 1, Job.release("w1")
    job = Job.claim(process_id: "w2")
    assert_equal "w2", job.claimed_by
    assert_equal 1, job.claims
  end

  test "retry! puts a failed job back in the queue" do
    RecordJob.perform_later("a")
    job = Job.claim(process_id: "w1")
    job.failed!(RuntimeError.new("nope"))

    assert_equal 0, Job.claimable.count
    job.retry!

    assert_not job.failed?
    assert_equal 1, Job.ready.count
  end

  test "concurrent claims never hand out the same job twice" do
    ActiveJob.perform_all_later(50.times.map { |i| RecordJob.new(i) })

    claimed = Concurrent::Array.new
    8.times.map { |worker|
      Thread.new do
        while (job = Job.claim(process_id: "w#{worker}"))
          claimed << job.id
        end
      end
    }.each(&:join)

    assert_equal 50, claimed.size
    assert_equal 50, claimed.uniq.size
  end
end
