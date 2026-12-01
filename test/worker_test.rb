require "test_helper"

class MongoQueue::WorkerTest < ActiveSupport::TestCase
  Job = MongoQueue::Job

  test "performs the jobs and removes them" do
    3.times { |i| RecordJob.perform_later(i) }

    MongoQueue::Worker.new.drain

    assert_equal [0, 1, 2], ApplicationJob::PERFORMED.sort
    assert_equal 0, Job.count
  end

  test "keeps finished jobs when preserve_finished_jobs is set" do
    RecordJob.perform_later("a")

    with_config(preserve_finished_jobs: true) { MongoQueue::Worker.new.drain }

    job = Job.first
    assert job.finished?
    assert_not job.claimed?
    assert_equal 0, Job.claimable.count
  end

  test "marks a job that raises as failed and keeps the error" do
    FailingJob.perform_later

    MongoQueue::Worker.new.drain

    job = Job.first
    assert job.failed?
    assert_equal "ArgumentError", job.error["class"]
    assert_equal "boom", job.error["message"]
    assert job.error["backtrace"].any?
  end

  test "runs the retries Active Job enqueues with retry_on" do
    FlakyJob.perform_later("done")

    MongoQueue::Worker.new.drain

    assert_equal ["done"], ApplicationJob::PERFORMED
    assert_equal 0, Job.count
  end

  test "leaves scheduled jobs and other queues alone" do
    RecordJob.set(wait: 1.hour).perform_later("later")
    RecordJob.set(queue: "mail").perform_later("mail")
    RecordJob.perform_later("now")

    MongoQueue::Worker.new(queues: ["default"]).drain

    assert_equal ["now"], ApplicationJob::PERFORMED
    assert_equal 2, Job.count
  end

  test "runs up to its number of threads at the same time" do
    4.times { SlowJob.perform_later(0.3) }

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    MongoQueue::Worker.new(threads: 4).drain
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started

    assert_equal 4, ApplicationJob::PERFORMED.size
    assert_operator elapsed, :<, 0.9
  end

  test "two workers perform every job exactly once" do
    ActiveJob.perform_all_later(40.times.map { |i| RecordJob.new(i) })

    2.times.map { Thread.new { MongoQueue::Worker.new(threads: 3).drain } }.each(&:join)

    assert_equal (0...40).to_a, ApplicationJob::PERFORMED.sort
  end

  test "start runs jobs as they arrive until it is stopped" do
    worker = MongoQueue::Worker.new
    thread = Thread.new { worker.start }

    RecordJob.perform_later("a")
    wait_until { ApplicationJob::PERFORMED.any? }
    worker.stop
    thread.join(5)

    assert_equal ["a"], ApplicationJob::PERFORMED
    assert_not thread.alive?
  end

  test "a stopping worker releases the jobs it could not finish" do
    SlowJob.perform_later(5)
    worker = MongoQueue::Worker.new
    thread = Thread.new { worker.start }
    wait_until { Job.claimed.exists? }

    with_config(shutdown_timeout: 0.1) do
      worker.stop
      thread.join(5)
    end

    job = Job.first
    assert_not job.claimed?
    assert_equal 0, job.claims
    assert_equal 1, Job.ready.count
  end

  private

  def wait_until(timeout: 5)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    until yield
      raise "timed out" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      sleep 0.02
    end
  end
end
