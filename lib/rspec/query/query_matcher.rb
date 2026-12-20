module RSpec
  module Query
    # query / make_queries / only_query / write_to_database. See RSpec::Matchers#query.
    #
    # Every target normalizes to a key, a table name or a Regexp over the SQL,
    # with an expected count: an Integer, a Range, or nil ("at least once").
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

      # A target's key: a Regexp stays a pattern; anything else is a table name.
      def self.key(target)
        target.is_a?(Regexp) ? target : RSpec::Query.table_name(target)
      end

      def self.hit?(query, key)
        key.is_a?(Regexp) ? key.match?(query.sql) : query.tables.include?(key)
      end

      def initialize(targets, only: false, writes: false)
        targets = targets.dup
        counts = targets.last.is_a?(Hash) ? targets.pop : {}
        @only = only
        @writes = writes
        @hash_given = counts.any?
        @expected = {}
        @total = nil

        targets.each { |target| expect_target(target, nil) }
        counts.each { |target, count| expect_target(target, validate_count(target, count)) }

        raise ArgumentError, "only_query needs at least one table or pattern; use `not_to query` to forbid every query" if only && @expected.empty?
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
        @pattern = self.class.pattern(pattern)
        return self unless @only

        regexp = @pattern.is_a?(Regexp) ? @pattern : Regexp.new(Regexp.escape(@pattern))
        raise ArgumentError, "only_query can't be narrowed with matching; to also allow queries matching a pattern, " \
                             "list it as a target: `only_query(..., #{regexp.inspect})`"
      end

      # --- matcher protocol ------------------------------------------------

      def matches?(block)
        capture(block)

        if @expected.empty?
          @marked = @scope.to_a
          return satisfied?(@total, @scope.size)
        end

        @actual = @expected.keys.to_h { |key| [key, hits(key).size] }
        @failing = @expected.reject { |key, count| satisfied?(count, @actual[key]) }.keys
        @unlisted = @only ? @scope.reject { |query| listed?(query) } : []
        @marked = @scope.select { |query| @unlisted.include?(query) || @failing.any? { |key| self.class.hit?(query, key) } }
        @failing.empty? && @unlisted.empty?
      end

      def does_not_match?(block)
        refuse_negation!
        capture(block)

        @marked = @expected.empty? ? @scope.to_a : @scope.select { |query| @expected.keys.any? { |key| self.class.hit?(query, key) } }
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

      def expect_target(target, count)
        key = self.class.key(target)
        raise ArgumentError, "#{key.inspect} is listed more than once" if @expected.key?(key)

        @expected[key] = count
      end

      def hits(key)
        @scope.select { |query| self.class.hit?(query, key) }
      end

      # only_query: a query is listed if it matches a listed pattern, or touches only listed tables.
      def listed?(query)
        patterns, tables = @expected.keys.partition { |key| key.is_a?(Regexp) }
        patterns.any? { |pattern| pattern.match?(query.sql) } || (query.tables - tables).empty?
      end

      # A hash entry as written in a call: `users: 2`, `/x/ => 2`.
      def pair(key, count)
        key.is_a?(Regexp) ? "#{key.inspect} => #{count}" : "#{literal(key).delete_prefix(":")}: #{count}"
      end

      # A key as written in a call: `:users`, `/x/`.
      def literal(key)
        key.is_a?(Regexp) ? key.inspect : key.to_sym.inspect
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
          hash = @expected.keys.map { |key| pair(key, count) }.join(", ")
          raise ArgumentError, "a count chain applies to one target; " \
                               "put per-target counts in a hash instead, e.g. `#{matcher_name}(#{hash})`"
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
          targets = @expected.keys.map { |key| literal(key) }.join(", ")
          raise ArgumentError, "counts can't be used with not_to; use " \
                               "`not_to #{matcher_name}(#{targets})` to forbid those, or `to` with the counts you expect"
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
        lines = @expected.map do |key, count|
          status = @failing.include?(key) ? "expected #{count_phrase(count || (1..))}" : "ok"
          "  #{label(key)}: #{@actual[key]} (#{status})"
        end
        unlisted = @unlisted.flat_map(&:tables).tally.except(*@expected.keys)
        lines += unlisted.map { |table, count| "  #{table}: #{count} (not listed)" }
        lines.join("\n")
      end

      def listing
        Formatter.list(@queries, marked: @marked)
      end

      def observed
        return "it made #{Formatter.pluralize(@scope.size, "#{"matching " if @pattern}#{@writes ? "write" : "query"}")}" if @expected.empty?

        key = @expected.keys.first
        if key.is_a?(Regexp)
          "#{Formatter.pluralize(@actual[key], @writes ? "write" : "query")} matched #{key.inspect}"
        else
          "it #{@writes ? "wrote to" : "queried"} #{key.inspect} #{Formatter.pluralize(@actual[key], "time")}"
        end
      end

      # Summary label: tables bare, patterns as written.
      def label(key)
        key.is_a?(Regexp) ? key.inspect : key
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

      # What the block should query: "the database", or the targets with their counts.
      def object(joiner)
        return ["the database", (count_phrase(@total) if @total)].compact.join(" ") if @expected.empty?

        counted = @expected.values.any?
        words = @expected.map do |key, count|
          counted ? "#{key.inspect} #{count_phrase(count || (1..))}" : key.inspect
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
