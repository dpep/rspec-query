module RSpec
  module Query
    # The queries a block made. Narrowing methods return Queries, so they chain.
    # After #writes, tables and touching mean the tables written.
    class Queries
      include Enumerable

      def initialize(queries = [], writes: false)
        @queries = queries.to_a.freeze
        @writes = writes
      end

      def each(&) = @queries.each(&)
      def size = @queries.size
      def empty? = @queries.empty?
      def [](index) = @queries[index]
      def last(...) = @queries.last(...)
      def to_a = @queries

      def select(&block)
        return enum_for(:select) unless block

        narrow(@queries.select(&block))
      end
      alias_method :filter, :select

      def reject(&block)
        return enum_for(:reject) unless block

        narrow(@queries.reject(&block))
      end

      def tables = @queries.flat_map { |q| @writes ? q.write_tables : q.tables }.uniq
      def reads = Queries.new(@queries.select(&:read?))
      def writes = Queries.new(@queries.select(&:write?), writes: true)

      def touching(target)
        table = RSpec::Query.table_name(target)
        narrow(@queries.select { |q| q.touches?(table, writes: @writes) })
      end

      # A Regexp, or a String matched as a substring of the SQL, comments aside.
      def matching(pattern)
        matches =
          case pattern
          when Regexp then ->(sql) { pattern.match?(sql) }
          when String then ->(sql) { sql.include?(pattern) }
          else raise ArgumentError, "expected a Regexp or String, got #{pattern.inspect}"
          end

        narrow(@queries.select { |q| matches.call(q.sql_without_comments) })
      end

      def inspect
        ["#<RSpec::Query::Queries size=#{size}>", (Formatter.list(self) unless empty?)].compact.join("\n")
      end

      # One Queries per N+1: reads repeated from one call stack. A batch's first
      # page is an ordinary load, so a find_each run once per record repeats it;
      # its later pages, which add a cursor and so fingerprint differently, repeat by design.
      def n_plus_ones
        first_pages = reads.select(&:batch?).group_by(&:call_stack).transform_values { |pages| pages.first.fingerprint }

        reads.reject { |q| q.batch? && q.fingerprint != first_pages[q.call_stack] }
          .group_by { |q| [q.fingerprint, q.call_stack] }
          .values
          .select { |group| group.size > 1 }
          .map { |group| Queries.new(group) }
      end

      private

      def narrow(queries) = Queries.new(queries, writes: @writes)
    end
  end
end
