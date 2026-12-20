module RSpec
  module Query
    # cause_n_plus_one. See RSpec::Matchers#cause_n_plus_one.
    class NPlusOneMatcher
      include RSpec::Matchers::Composable

      def initialize
        @targets = []
        @pattern = nil
      end

      # Only groups whose queries touch any of these tables or models, or match any of these patterns.
      def on(*targets)
        raise ArgumentError, "on needs at least one table, model or pattern" if targets.empty?

        keys = targets.map { |target| QueryMatcher.key(target) }
        if @targets.any?
          raise ArgumentError, "on takes every target in one call: " \
                               "`on(#{(@targets + keys).map { |key| QueryMatcher.literal(key) }.join(", ")})`"
        end

        @targets = keys
        self
      end

      # Only groups whose SQL matches: a Regexp, or a String substring.
      def matching(pattern)
        Queries.new.matching(pattern) # raises now on a bad pattern, not when the block runs
        QueryMatcher.refuse_second_matching!(@pattern, pattern)
        @pattern = pattern
        self
      end

      def matches?(block)
        QueryMatcher.require_block!(block, "cause_n_plus_one", "to cause_n_plus_one")
        find_groups(block)
      end

      def does_not_match?(block)
        QueryMatcher.require_block!(block, "cause_n_plus_one", "not_to cause_n_plus_one")
        !find_groups(block)
      end

      def supports_block_expectations? = true
      # true, so require_block! refuses a value instead of RSpec's deprecation warning
      def supports_value_expectations? = true

      def description
        desc = "cause N+1 queries"
        desc += " on #{Formatter.sentence(@targets.map(&:inspect), "or")}" if @targets.any?
        desc += " matching #{@pattern.inspect}" if @pattern
        desc
      end

      def failure_message
        head = "expected block to #{description}"
        return "#{head}, but no queries were made" if @queries.empty?
        return "#{head}, but #{no_repeats}\n#{Formatter.list(@queries)}" if @all_groups.empty?

        "#{head}, but found #{@all_groups.size} elsewhere:\n#{groups(@all_groups)}"
      end

      def failure_message_when_negated
        "expected block not to #{description}, but found #{@groups.size}:\n#{groups(@groups)}"
      end

      private

      def find_groups(block)
        @queries = RSpec::Query.capture(&block)
        @all_groups = @queries.n_plus_ones
        @groups = @all_groups.select { |group| wanted?(group) }
        @groups.any?
      end

      def wanted?(group)
        return false if @targets.any? && group.none? { |query| @targets.any? { |key| QueryMatcher.hit?(query, key) } }
        return false if @pattern && group.matching(@pattern).empty?

        true
      end

      # The listing shows repeats; say why they didn't count. With no N+1, reads
      # repeated from one call stack are a batch's later pages.
      def no_repeats
        repeated = @queries.reads.group_by(&:fingerprint).values.select { |group| group.size > 1 }
        return "no query repeated" if repeated.empty?

        pages, stacks = repeated.partition { |group| group.map(&:call_stack).uniq.one? }
        reasons = []
        reasons << "#{stacks.sum(&:size)} identical queries came from different call stacks" if stacks.any?
        reasons << "#{pages.sum(&:size)} identical queries were later pages of find_each or in_batches, which don't count" if pages.any?
        reasons.join(", and ")
      end

      def groups(groups)
        groups.map { |group| Formatter.group(group) }.join("\n")
      end
    end
  end
end
