require "active_support/backtrace_cleaner"
require "active_support/executor"
require "concurrent/map"
require "pathname"

module RSpec
  module Query
    # Runs a block and returns the Queries it made.
    module Capture
      LIB_DIR = File.realpath("../..", __dir__) + "/"
      RSPEC_CORE = %r{/lib/rspec/core/}
      # RubyGems' install layout, gems/<name>-<version>/, under any prefix
      INSTALLED_GEM = %r{/gems/[^/]+-\d[^/]*/}
      IGNORABLE = %i[schema transaction cached].freeze
      UNCOUNTED = :rspec_query_uncounted

      # Keeps app and spec frames. BacktraceCleaner.new already silences gems,
      # stdlib and <internal:>; Rails.backtrace_cleaner would also drop spec/.
      # No path filters: they run before silencers, which then see relative paths.
      CLEANER = ActiveSupport::BacktraceCleaner.new.tap do |cleaner|
        cleaner.add_silencer { |line| line.start_with?(LIB_DIR) }
        # gems outside Gem.path, as in a standalone bundle
        cleaner.add_silencer { |line| line.match?(INSTALLED_GEM) }
      end

      module_function

      # The nearest directory, from dir up, that holds spec/: where RSpec itself
      # looks for the project. Real path, so frames compare as real paths too.
      def project_root(dir)
        root = Pathname(dir).ascend.find { |path| path.join("spec").exist? } || dir
        File.realpath(root)
      end

      LAUNCH_DIR = Dir.pwd
      ROOT = project_root(LAUNCH_DIR)
      REALPATHS = Concurrent::Map.new

      def call(&block)
        ignore = RSpec::Query.ignore.dup
        validate!(ignore)
        materialize_transactions

        queries = []
        mutex = Mutex.new
        callback = lambda do |*, payload|
          next if ActiveSupport::IsolatedExecutionState[UNCOUNTED] || ignored?(payload, ignore)

          query = Query.from_payload(payload, backtrace:, run: executor_run)
          mutex.synchronize { queries << query }
        end

        ActiveSupport::Notifications.subscribed(callback, "sql.active_record", &block)
        Queries.new(mutex.synchronize { queries.dup })
      end

      # Hides this gem's own queries from a capture around them, whatever it
      # ignores: a compound runs one matcher inside another's block.
      def uncounted
        ActiveSupport::IsolatedExecutionState[UNCOUNTED] = true
        yield
      ensure
        ActiveSupport::IsolatedExecutionState.delete(UNCOUNTED)
      end

      # A lazy BEGIN/SAVEPOINT opened before the block would otherwise fire on
      # the block's first query. Mirrors assert_queries_count, for every pool.
      def materialize_transactions
        ActiveRecord::Base.connection_handler.connection_pool_list(:all).each do |pool|
          pool.active_connection?&.materialize_transactions
        end
      end

      # The Rails executor run (one request or job) this thread is in, as an id.
      # Rails.application.executor is a subclass made per app.
      def executor_run
        ActiveSupport::Executor.subclasses.each do |executor|
          run = ActiveSupport::IsolatedExecutionState[executor.active_key]
          return run.object_id if run
        end
        nil
      end

      # "path:line" for each app frame, nearest first. Labels are dropped: their
      # quoting differs across Ruby versions and the line already says it.
      def backtrace
        clean(caller_locations.map { |loc| "#{loc.path}:#{loc.lineno}" })
      end

      # App frames as real paths, relative to ROOT. Never reads the current
      # directory: the block may change it, or delete it.
      def clean(lines)
        lines = lines.map { |line| realpath(line) }
        CLEANER.clean(drop_launcher(lines)).map { |line| line.delete_prefix("#{ROOT}/") }
      end

      # Frames outward of RSpec's outermost frame started the run (bin/rspec,
      # bundle exec, rake), wherever they're installed.
      def drop_launcher(lines)
        outermost = lines.rindex { |line| line.match?(RSPEC_CORE) }
        outermost ? lines[0...outermost] : lines
      end

      # "path:line" with the path resolved, relative ones against LAUNCH_DIR.
      def realpath(line)
        path, _, lineno = line.rpartition(":")
        real = REALPATHS.compute_if_absent(path) do
          File.realpath(path, LAUNCH_DIR)
        rescue SystemCallError
          path
        end
        "#{real}:#{lineno}"
      end

      def ignored?(payload, ignore)
        ignore.any? do |entry|
          case entry
          when :schema then payload[:name] == "SCHEMA"
          when :transaction then payload[:name] == "TRANSACTION"
          when :cached then payload[:cached]
          else entry.match?(payload[:sql])
          end
        end
      end

      def validate!(ignore)
        invalid = ignore.reject { |entry| IGNORABLE.include?(entry) || entry.is_a?(Regexp) }
        return if invalid.empty?

        raise ArgumentError,
          "RSpec::Query.ignore accepts #{IGNORABLE.map(&:inspect).join(", ")} or a Regexp, got #{invalid.map(&:inspect).join(", ")}"
      end
    end
  end
end
