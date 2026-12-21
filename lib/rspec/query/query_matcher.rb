module RSpec
  module Query
    # query / make_queries / only_query / write_to_database. See RSpec::Matchers#query.
    #
    # Every target normalizes to a key, a table name or a Regexp over the SQL,
    # with an expected count: an Integer, a Range, or nil ("at least once").
    class QueryMatcher
      include RSpec::Matchers::Composable

      # as in rspec-mocks: at_least(:once)
      COUNT_WORDS = { once: 1, twice: 2, thrice: 3 }.freeze

      # A target's key: a Regexp stays a pattern; anything else is a Table.
      def self.key(target)
        target.is_a?(Regexp) ? target : RSpec::Query.table(target)
      end

      def self.hit?(query, key, writes: false)
        key.is_a?(Regexp) ? key.match?(query.sql_without_comments) : query.touches?(key, writes:)
      end

      # A key as written in a call: `:users`, `/x/`.
      def self.literal(key)
        key.is_a?(Regexp) ? key.inspect : key.name.to_sym.inspect
      end

      def self.require_block!(block, name, usage)
        return if block.is_a?(Proc)

        raise ArgumentError, "#{name} needs a block: `expect { ... }.#{usage}`"
      end

      # Each chain is used at most once: a second `matching` would silently replace the first.
      def self.refuse_second_matching!(old, new)
        return unless old

        sources = [old, new].map do |pattern|
          next Regexp.escape(pattern) if pattern.is_a?(String)

          pattern.options.zero? ? pattern.source : pattern.to_s
        end
        both = Regexp.new(sources.map { |source| "(?=.*#{source})" }.join, Regexp::MULTILINE)
        raise ArgumentError, "matching takes one pattern, and this already matches #{old.inspect}; " \
                             "to require both, use `matching(#{both.inspect})`"
      end

      # name: what the caller wrote, for messages that suggest a rewrite.
      def initialize(targets, only: false, writes: false, name: nil)
        targets = targets.dup
        @name = name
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
      def thrice = exactly(3)
      def exactly(count) = set_count(integer!(count), "exactly(#{count.inspect})")
      def at_least(count) = set_count(integer!(count).., "at_least(#{count.inspect})")
      def at_most(count) = set_count(0..integer!(count), "at_most(#{count.inspect})")

      # between(2, 3) or between(2..3); open ends are at_least and at_most
      def between(*bounds)
        range =
          case bounds
          in [Range => r] then r
          in [Integer => min, Integer => max] then min..max
          else nil
          end
        valid = range && [range.begin, range.end].all? { |n| n.is_a?(Integer) && n >= 0 } && range.any?
        unless valid
          raise ArgumentError, "between needs a non-empty Range or two non-negative Integers, the smaller first, got #{bounds.map(&:inspect).join(", ")}"
        end

        set_count(range, "between(#{bounds.map(&:inspect).join(", ")})")
      end

      # syntactic sugar: exactly(n).times
      def times = self
      alias_method :time, :times

      # Narrows to queries whose SQL matches: a Regexp, or a String substring.
      def matching(pattern)
        Queries.new.matching(pattern) # raises now on a bad pattern, not when the block runs
        self.class.refuse_second_matching!(@pattern, pattern)
        @pattern = pattern
        return self unless @only

        regexp = @pattern.is_a?(Regexp) ? @pattern : Regexp.new(Regexp.escape(@pattern))
        raise ArgumentError, "only_query can't be narrowed with matching; to also allow queries matching a pattern, " \
                             "list it as a target: `only_query(..., #{regexp.inspect})`"
      end

      # --- matcher protocol ------------------------------------------------

      def matches?(block)
        self.class.require_block!(block, matcher_name, "to #{matcher_name}(...)")
        capture(block)

        if @expected.empty?
          @marked = @scope.to_a
          return satisfied?(@total, @scope.size)
        end

        @actual = @expected.keys.to_h { |key| [key, hits(key).size] }
        @failing = @expected.reject { |key, count| satisfied?(count, @actual[key]) }.keys
        @unlisted = @only ? @scope.reject { |query| listed?(query) } : []
        @marked = @scope.select { |query| @unlisted.include?(query) || @failing.any? { |key| self.class.hit?(query, key, writes: @writes) } }
        @failing.empty? && @unlisted.empty?
      end

      def does_not_match?(block)
        self.class.require_block!(block, matcher_name, "not_to #{matcher_name}(...)")
        refuse_negation!
        capture(block)

        @marked = @expected.empty? ? @scope.to_a : @scope.select { |query| @expected.keys.any? { |key| self.class.hit?(query, key, writes: @writes) } }
        @marked.empty?
      end

      def supports_block_expectations? = true
      # true, so require_block! refuses a value instead of RSpec's deprecation warning
      def supports_value_expectations? = true

      def description
        "#{verb} #{object("and")}"
      end

      def failure_message
        head = "expected block to #{description}"
        return "#{head}, but no queries were made" if @queries.empty?
        return "#{head}\n#{summary}\n#{listing}" if summary?

        "#{head}, but #{observed}\n#{listing}"
      end

      def failure_message_when_negated
        head = "expected block not to #{verb} #{object("or")}"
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
        TableNames.refuse_typos!(@expected.keys, @queries)
        @scope = @writes ? @queries.writes : @queries
        @scope = @scope.matching(@pattern) if @pattern
      end

      def expect_target(target, count)
        key = self.class.key(target)
        listed = @expected.keys.any? { |other| key.is_a?(Regexp) ? key == other : key.overlaps?(other) }
        raise ArgumentError, "#{key.inspect} is listed more than once" if listed

        @expected[key] = count
      end

      def hits(key)
        @scope.select { |query| self.class.hit?(query, key, writes: @writes) }
      end

      # only_query: a query is listed if it matches a listed pattern, or touches only listed tables.
      # With no tables, only a SELECT (`SELECT 1`) is harmless; DDL and the unparsed are not.
      def listed?(query)
        return true if @expected.keys.any? { |key| key.is_a?(Regexp) && key.match?(query.sql_without_comments) }
        return query.read? if query.tables.empty?

        query.tables.all? { |table| listed_table?(table, query.database) }
      end

      def listed_table?(table, database)
        @expected.keys.any? { |key| key.is_a?(RSpec::Query::Table) && key.database?(database) && RSpec::Query.same_table?(key.name, table) }
      end

      # A hash entry as written in a call: `users: 2`, `/x/ => 2`.
      def pair(key, count)
        key.is_a?(Regexp) ? "#{key.inspect} => #{count}" : "#{self.class.literal(key).delete_prefix(":")}: #{count}"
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

      def integer!(count)
        count = COUNT_WORDS.fetch(count, count)
        return count if count.is_a?(Integer) && count >= 0

        hint = "; for a range, use `between(#{count.inspect})`" if count.is_a?(Range)
        raise ArgumentError, "count must be a non-negative Integer, got #{count.inspect}#{hint}"
      end

      def set_count(count, chain)
        if @hash_given || @expected.size > 1
          hash = @expected.keys.map { |key| pair(key, count) }.join(", ")
          raise ArgumentError, "a count chain applies to one target; " \
                               "put per-target counts in a hash instead, e.g. `#{matcher_name}(#{hash})`"
        end

        refuse_second_count!(count) if @count_chain

        @count_chain = chain
        if @expected.empty?
          @total = count
        else
          @expected[@expected.keys.first] = count
        end
        self
      end

      # A second chain would silently replace the first. When both can hold, name the one count that says so.
      def refuse_second_count!(count)
        head = "#{matcher_name} already has a count, #{@count_chain}"
        bounds = [@expected.empty? ? @total : @expected.values.first, count].map do |c|
          c.is_a?(Range) ? [c.begin || 0, c.end] : [c, c]
        end
        min = bounds.map(&:first).max
        max = bounds.filter_map(&:last).min
        raise ArgumentError, "#{head}; give it one count" if max && min > max
        raise ArgumentError, "#{head}; use one count: `exactly(#{min})`" if min == max
        raise ArgumentError, "#{head}; use one count: `at_least(#{min})`" if max.nil?
        raise ArgumentError, "#{head}; use one count: `at_most(#{max})`" if min.zero?

        raise ArgumentError, "#{head}; use one count: `between(#{min}..#{max})`"
      end

      # Each refusal says what to write instead.
      def refuse_negation!
        if @only
          raise ArgumentError, "only_query can't be used with not_to; use `not_to query(:table)` " \
                               "to forbid a table, or `to only_query(...)` with the tables you expect"
        end

        if @hash_given
          targets = @expected.keys.map { |key| self.class.literal(key) }.join(", ")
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
        databases = Formatter.several_databases?
        unlisted = @unlisted.flat_map do |query|
          tables = query.tables.empty? ? ["(no tables)"] : query.tables.reject { |table| listed_table?(table, query.database) }
          tables.map { |table| Formatter.with_database(table, query, databases) }
        end.tally
        lines += unlisted.map { |table, count| "  #{table}: #{count} (not listed)" }
        lines.join("\n")
      end

      def listing
        Formatter.list(@queries, marked: @marked)
      end

      def observed
        noun = "#{"matching " if @pattern}#{@writes ? "write" : "query"}"
        return "it made #{Formatter.pluralize(@scope.size, noun)}" if @expected.empty?

        key = @expected.keys.first
        if key.is_a?(Regexp)
          "#{Formatter.pluralize(@actual[key], noun)} matched #{key.inspect}"
        elsif @pattern
          "it made #{Formatter.pluralize(@actual[key], noun)} #{@writes ? "to" : "on"} #{key.inspect}"
        else
          "it #{@writes ? "wrote to" : "queried"} #{key.inspect} #{Formatter.pluralize(@actual[key], "time")}"
        end
      end

      # Summary label: tables bare, patterns as written.
      def label(key)
        key.is_a?(Regexp) ? key.inspect : key
      end

      def narrowed? = @writes || @pattern

      def matcher_name
        return @name if @name
        return "write_to_database" if @writes

        @only ? "only_query" : "query"
      end

      def verb
        return "write to" if @writes

        @only ? "only query" : "query"
      end

      # What the block should query: "the database", or the targets, then the
      # narrowing, then the count. Several counts each follow their target, so
      # the narrowing trails them.
      def object(joiner)
        matching = " matching #{@pattern.inspect}" if @pattern
        return "the database#{matching}#{" #{count_phrase(@total)}" if @total}" if @expected.empty?
        return "#{Formatter.sentence(@expected.keys.map(&:inspect), joiner)}#{matching}" if @expected.values.none?

        if @expected.size == 1
          key, count = @expected.first
          return "#{key.inspect}#{matching} #{count_phrase(count)}"
        end

        words = @expected.map { |key, count| "#{key.inspect} #{count_phrase(count || (1..))}" }
        "#{Formatter.sentence(words, joiner)}#{", counting queries#{matching}" if @pattern}"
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
