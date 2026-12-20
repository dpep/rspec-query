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
      def to_a = @queries

      def tables = @queries.flat_map(&:tables).uniq
      def reads = Queries.new(@queries.select(&:read?))
      def writes = Queries.new(@queries.select(&:write?))

      def touching(target)
        table = RSpec::Query.table_name(target)
        Queries.new(@queries.select { |q| q.tables.include?(table) })
      end

      # One Queries per N+1 group. Implemented by lane B.
      def n_plus_ones
        raise NotImplementedError
      end
    end
  end
end
