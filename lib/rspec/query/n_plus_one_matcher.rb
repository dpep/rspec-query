module RSpec
  module Query
    # cause_n_plus_one. See RSpec::Matchers#cause_n_plus_one.
    class NPlusOneMatcher
      include RSpec::Matchers::Composable

      def matches?(block)
        @queries = RSpec::Query.capture(&block)
        @groups = @queries.n_plus_ones
        @groups.any?
      end

      def does_not_match?(block)
        !matches?(block)
      end

      def supports_block_expectations? = true
      def supports_value_expectations? = false

      def description
        "cause N+1 queries"
      end

      def failure_message
        head = "expected block to #{description}"
        return "#{head}, but no queries were made" if @queries.empty?

        "#{head}, but no query repeated\n#{Formatter.list(@queries)}"
      end

      def failure_message_when_negated
        groups = @groups.map { |group| Formatter.group(group) }
        "expected block not to #{description}, but found #{@groups.size}:\n#{groups.join("\n")}"
      end
    end
  end
end
