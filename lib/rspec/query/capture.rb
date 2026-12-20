require "active_support/backtrace_cleaner"

module RSpec
  module Query
    # Runs a block and returns the Queries it made.
    module Capture
      LIB_DIR = File.expand_path("../..", __dir__) + "/"
      BIN_DIRS = [Gem.bindir, RbConfig::CONFIG["bindir"]].uniq.map { |dir| "#{dir}/" }.freeze
      IGNORABLE = %i[schema transaction cached].freeze
      BATCHES = "/active_record/relation/batches"

      # Keeps app and spec frames. BacktraceCleaner.new already silences gems,
      # stdlib and <internal:>; Rails.backtrace_cleaner would also drop spec/.
      CLEANER = ActiveSupport::BacktraceCleaner.new.tap do |cleaner|
        cleaner.add_filter { |line| line.delete_prefix("#{Dir.pwd}/") }
        # filters run before silencers, so this gem's lib may be pwd-relative
        cleaner.add_silencer { |line| File.expand_path(line).start_with?(LIB_DIR) }
        # gem executables (bin/rspec, bin/bundle), which the gem silencer misses
        cleaner.add_silencer { |line| line.start_with?(*BIN_DIRS) }
      end

      module_function

      def call(&block)
        ignore = RSpec::Query.ignore.dup
        validate!(ignore)
        materialize_transactions

        queries = []
        mutex = Mutex.new
        callback = lambda do |*, payload|
          next if ignored?(payload, ignore)

          query = Query.from_payload(payload, **frames)
          mutex.synchronize { queries << query }
        end

        ActiveSupport::Notifications.subscribed(callback, "sql.active_record", &block)
        Queries.new(mutex.synchronize { queries.dup })
      end

      # A lazy BEGIN/SAVEPOINT opened before the block would otherwise fire on
      # the block's first query. Mirrors assert_queries_count, for every pool.
      def materialize_transactions
        ActiveRecord::Base.connection_handler.connection_pool_list(:all).each do |pool|
          pool.active_connection?&.materialize_transactions
        end
      end

      # backtrace: "path:line" for each app frame, nearest first. Labels are dropped:
      # their quoting differs across Ruby versions and the line already says it.
      #
      # batch: ActiveRecord's batch iteration issued the query, so a batches frame
      # comes before the first app frame. A query in the block find_each yields to
      # has an app frame first, so an N+1 inside the loop still counts.
      def frames
        lines = caller_locations.map { |loc| "#{loc.path}:#{loc.lineno}" }
        batch = lines.any? { |line| line.include?(BATCHES) } &&
                lines.take_while { |line| CLEANER.clean([line]).empty? }.any? { |line| line.include?(BATCHES) }

        { backtrace: CLEANER.clean(lines), batch: }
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
