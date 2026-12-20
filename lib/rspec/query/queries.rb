module RSpec
  module Query
    # The queries a block made. Narrowing methods return Queries, so they chain.
    class Queries
      include Enumerable

      def initialize(queries = [])
        @queries = queries.to_a.freeze
      end

      def each(&) = @queries.each(&)
      def size = @queries.size
      def empty? = @queries.empty?
      def [](index) = @queries[index]
      def last(...) = @queries.last(...)
      def to_a = @queries

      def select(&block)
        return enum_for(:select) unless block

        Queries.new(@queries.select(&block))
      end
      alias_method :filter, :select

      def reject(&block)
        return enum_for(:reject) unless block

        Queries.new(@queries.reject(&block))
      end

      def tables = @queries.flat_map(&:tables).uniq
      def reads = Queries.new(@queries.select(&:read?))
      def writes = Queries.new(@queries.select(&:write?))

      def touching(target)
        table = RSpec::Query.table_name(target)
        Queries.new(@queries.select { |q| q.touches?(table) })
      end

      # A Regexp, or a String matched as a substring of the SQL.
      def matching(pattern)
        matches =
          case pattern
          when Regexp then ->(sql) { pattern.match?(sql) }
          when String then ->(sql) { sql.include?(pattern) }
          else raise ArgumentError, "expected a Regexp or String, got #{pattern.inspect}"
          end

        Queries.new(@queries.select { |q| matches.call(q.sql) })
      end

      def inspect
        ["#<RSpec::Query::Queries size=#{size}>", (Formatter.list(self) unless empty?)].compact.join("\n")
      end

      # One Queries per N+1: reads repeated from one call stack. Batch loads repeat by design.
      def n_plus_ones
        reads.reject(&:batch?).group_by { |q| [q.fingerprint, q.call_stack] }
          .values
          .select { |group| group.size > 1 }
          .map { |group| Queries.new(group) }
      end
    end
  end
end
