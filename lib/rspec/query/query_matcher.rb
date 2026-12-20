module RSpec
  module Query
    # query / make_queries / only_query / write_to_database. See RSpec::Matchers#query.
    #
    # Every target normalizes to a table name with an expected count: an Integer,
    # a Range, or nil for a bare target ("at least once").
    class QueryMatcher
      include RSpec::Matchers::Composable

      # Stand-ins for Queries#matching (lane B), shared with NPlusOneMatcher.
      def self.pattern(pattern)
        return pattern if pattern.is_a?(Regexp) || pattern.is_a?(String)

        raise ArgumentError, "matching takes a Regexp or a String, got #{pattern.inspect}"
      end

      def self.narrow(queries, pattern)
        Queries.new(queries.select { |query| pattern.is_a?(Regexp) ? pattern.match?(query.sql) : query.sql.include?(pattern) })
      end

      def initialize(targets, only: false, writes: false)
        targets = targets.dup
        counts = targets.last.is_a?(Hash) ? targets.pop : {}
        @only = only
        @writes = writes
        @hash_given = counts.any?
        @expected = {}
        @total = nil

        targets.each { |target| expect_table(target, nil) }
        counts.each { |target, count| expect_table(target, validate_count(target, count)) }

        raise ArgumentError, "only_query needs at least one table; use `not_to query` to forbid every query" if only && @expected.empty?
      end

      # --- chained counts --------------------------------------------------

      def once = exactly(1)
      def twice = exactly(2)
      def exactly(count) = set_count(count, "exactly(#{count.inspect})") { count }
      def at_least(count) = set_count(count, "at_least(#{count.inspect})") { count.. }
      def at_most(count) = set_count(count, "at_most(#{count.inspect})") { 0..count }

      # syntactic sugar: exactly(n).times
      def times = self

      # Narrows to queries whose SQL matches: a Regexp, or a String substring.
      def matching(pattern)
        if @only
          raise ArgumentError, "only_query can't be narrowed with matching, since it's unclear whether unmatched " \
                               "queries may touch other tables; use `query(...).matching(...)`, or `capture_queries`"
        end

        @pattern = self.class.pattern(pattern)
        self
      end

      # --- matcher protocol ------------------------------------------------

      def matches?(block)
        capture(block)

        if @expected.empty?
          @marked = @scope.to_a
          return satisfied?(@total, @scope.size)
        end

        @actual = @expected.keys.to_h { |table| [table, @scope.touching(table).size] }
        @failing = @expected.reject { |table, count| satisfied?(count, @actual[table]) }.keys
        @unlisted = @only ? @scope.tables - @expected.keys : []
        @marked = @scope.select { |query| query.tables.intersect?(@failing + @unlisted) }
        @failing.empty? && @unlisted.empty?
      end

      def does_not_match?(block)
        refuse_negation!
        capture(block)

        @marked = @expected.empty? ? @scope.to_a : @scope.select { |query| query.tables.intersect?(@expected.keys) }
        @marked.empty?
      end

      def supports_block_expectations? = true
      def supports_value_expectations? = false

      def description
        "#{verb} #{object("and")}#{narrowing}"
      end

      def failure_message
        head = "expected block to #{description}"
        return "#{head}, but no queries were made" if @queries.empty?
        return "#{head}\n#{summary}\n#{listing}" if summary?

        "#{head}, but #{observed}\n#{listing}"
      end

      def failure_message_when_negated
        head = "expected block not to #{verb} #{object("or")}#{narrowing}"
        return "#{head}, but no queries were made" if @queries.empty?

        observed =
          if @expected.empty? && !narrowed?
            "it made #{Formatter.pluralize(@marked.size, "query")}"
          else
            "#{@marked.size} of #{Formatter.pluralize(@queries.size, "query")} did"
          end

        "#{head}, but #{observed}\n#{listing}"
      end

      private

      def capture(block)
        @queries = RSpec::Query.capture(&block)
        @scope = @writes ? @queries.writes : @queries
        @scope = self.class.narrow(@scope, @pattern) if @pattern
      end

      def expect_table(target, count)
        table = RSpec::Query.table_name(target)
        raise ArgumentError, "#{table.inspect} is listed more than once" if @expected.key?(table)

        @expected[table] = count
      end

      def validate_count(target, count)
        valid =
          case count
          when Integer then count >= 0
          when Range
            [count.begin, count.end].all? { |bound| bound.nil? || (bound.is_a?(Integer) && bound >= 0) }
          end
        return count if valid

        raise ArgumentError, "count for #{target.inspect} must be a non-negative Integer or Range, got #{count.inspect}"
      end

      def set_count(count, chain)
        unless count.is_a?(Integer) && count >= 0
          raise ArgumentError, "count must be a non-negative Integer, got #{count.inspect}"
        end

        if @hash_given || @expected.size > 1
          hash = @expected.keys.map { |table| "#{table}: #{count}" }.join(", ")
          raise ArgumentError, "a count chain applies to one table; " \
                               "put per-table counts in a hash instead, e.g. `#{matcher_name}(#{hash})`"
        end

        @count_chain = chain
        if @expected.empty?
          @total = yield
        else
          @expected[@expected.keys.first] = yield
        end
        self
      end

      # Each refusal says what to write instead.
      def refuse_negation!
        if @only
          raise ArgumentError, "only_query can't be used with not_to; use `not_to query(:table)` " \
                               "to forbid a table, or `to only_query(...)` with the tables you expect"
        end

        if @hash_given
          tables = @expected.keys.map { |table| ":#{table}" }.join(", ")
          raise ArgumentError, "per-table counts can't be used with not_to; use " \
                               "`not_to #{matcher_name}(#{tables})` to forbid those tables, or `to` with the counts you expect"
        end

        return unless @count_chain

        raise ArgumentError, "a count (#{@count_chain}) can't be used with not_to; " \
                             "use `to` with a count, or `not_to` without one"
      end

      def satisfied?(count, actual)
        case count
        when nil then actual.positive?
        when Range then count.cover?(actual)
        else actual == count
        end
      end

      def summary?
        @only || @expected.size > 1
      end

      def summary
        lines = @expected.map do |table, count|
          status = @failing.include?(table) ? "expected #{count_phrase(count || (1..))}" : "ok"
          "  #{table}: #{@actual[table]} (#{status})"
        end
        lines += @unlisted.map { |table| "  #{table}: #{@scope.touching(table).size} (not listed)" }
        lines.join("\n")
      end

      def listing
        Formatter.list(@queries, marked: @marked)
      end

      def observed
        return "it made #{Formatter.pluralize(@scope.size, "#{"matching " if @pattern}#{@writes ? "write" : "query"}")}" if @expected.empty?

        table = @expected.keys.first
        "it #{@writes ? "wrote to" : "queried"} #{table.inspect} #{Formatter.pluralize(@actual[table], "time")}"
      end

      def narrowed? = @writes || @pattern

      def narrowing
        @pattern ? " matching #{@pattern.inspect}" : ""
      end

      def matcher_name
        return "write_to_database" if @writes

        @only ? "only_query" : "query"
      end

      def verb
        return "write to" if @writes

        @only ? "only query" : "query"
      end

      # What the block should query: "the database", or the tables with their counts.
      def object(joiner)
        return ["the database", (count_phrase(@total) if @total)].compact.join(" ") if @expected.empty?

        counted = @expected.values.any?
        words = @expected.map do |table, count|
          counted ? "#{table.inspect} #{count_phrase(count || (1..))}" : table.inspect
        end
        Formatter.sentence(words, joiner)
      end

      def count_phrase(count)
        return "exactly #{Formatter.pluralize(count, "time")}" if count.is_a?(Integer)

        min = count.begin || 0
        max = count.end && (count.exclude_end? ? count.end - 1 : count.end)

        if max.nil?
          min.zero? ? "any number of times" : "at least #{Formatter.pluralize(min, "time")}"
        elsif min.zero?
          "at most #{Formatter.pluralize(max, "time")}"
        elsif min == max
          "exactly #{Formatter.pluralize(min, "time")}"
        else
          "#{min} to #{max} times"
        end
      end
    end
  end
end
