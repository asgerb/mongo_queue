require "concurrent"
require "securerandom"
require "socket"

module MongoQueue
  ##
  # Runs the jobs in the queue: polls for claimable jobs and performs up to
  # +threads+ of them at a time on a thread pool.
  #
  # While it runs it renews the lease of its jobs (see MongoQueue::Job). When
  # it is stopped it lets running jobs finish for +shutdown_timeout+ seconds
  # and releases the rest for another worker.
  class Worker
    # Identifies this worker on the jobs it claims.
    attr_reader :id

    # Starts a worker that stops on INT or TERM. Blocks until it has stopped.
    def self.run(**)
      worker = new(**)
      %w[INT TERM].each { |signal| trap(signal) { worker.stop } }
      worker.start
    end

    def initialize(queues: config.queues, threads: config.threads, polling_interval: config.polling_interval)
      @queues = Array(queues)
      @threads = [threads.to_i, 1].max
      @polling_interval = polling_interval
      @id = "#{Socket.gethostname}:#{Process.pid}:#{SecureRandom.hex(4)}"
      @stopping = false
    end

    # Runs jobs until #stop is called. Blocks.
    def start
      work
    end

    # Runs the jobs that are claimable now, and the ones they enqueue, then
    # returns. For tests and one-off runs.
    def drain
      work(until_empty: true)
    end

    # Makes #start return once running jobs are done. Safe to call from a
    # signal handler.
    def stop
      @stopping = true
    end

    def stopping?
      @stopping
    end

    private

    def config
      MongoQueue.config
    end

    def work(until_empty: false)
      @stopping = false
      @pool = Concurrent::FixedThreadPool.new(@threads)
      @slots = Concurrent::Semaphore.new(@threads)
      @wake = Concurrent::Event.new
      heartbeat = start_heartbeat
      log "started, queues: #{@queues.join(",")}, threads: #{@threads}"

      until stopping?
        next if dispatch_next
        break if until_empty && idle?
        @wake.wait(@polling_interval)
        @wake.reset
      end
    ensure
      shutdown(heartbeat)
    end

    # Claims a job and hands it to the pool, if a thread is free and a job is
    # claimable.
    #
    # @return [Boolean] whether a job was dispatched
    def dispatch_next
      return false unless @slots.try_acquire

      job = claim
      if job.nil?
        @slots.release
        return false
      end

      @pool.post do
        perform(job)
      ensure
        @slots.release
        @wake.set
      end
      true
    rescue => error
      # Typically the database being unreachable; try again after the interval.
      @slots.release
      report(error)
      false
    end

    def claim
      silence_polling { Job.claim(process_id: id, queues: @queues) }
    end

    def perform(job)
      Rails.application.reloader.wrap(source: "application.mongo_queue") { job.perform }
      job.finished!
    rescue Exception => error # rubocop:disable Lint/RescueException
      job.failed!(error)
      log "#{job.job_class} (#{job.active_job_id}) failed: #{error.class}: #{error.message}", level: :error
    end

    def idle?
      @slots.available_permits == @threads
    end

    def start_heartbeat
      stop_signal = Queue.new
      thread = Thread.new do
        Thread.current.name = "mongo_queue_heartbeat"
        until stop_signal.pop(timeout: config.heartbeat_interval)
          begin
            silence_polling { Job.extend_leases(id) }
          rescue => error
            report(error)
          end
        end
      end
      [thread, stop_signal]
    end

    def shutdown((heartbeat, stop_signal))
      @pool&.shutdown
      finished = @pool.nil? || @pool.wait_for_termination(config.shutdown_timeout)
      @pool&.kill unless finished
      stop_signal&.push(true)
      heartbeat&.join(5)
      released = Job.release(id)
      log "stopped#{", released #{released} unfinished job(s)" if released.positive?}"
    rescue => error
      report(error)
    end

    def silence_polling(&)
      logger = Rails.logger
      if config.silence_polling && logger.respond_to?(:silence)
        logger.silence(&)
      else
        yield
      end
    end

    def report(error)
      log "#{error.class}: #{error.message}", level: :error
      Rails.error.report(error, handled: true, source: "application.mongo_queue")
    end

    def log(message, level: :info)
      Rails.logger&.public_send(level, "[MongoQueue] worker #{id} #{message}")
    end
  end
end
