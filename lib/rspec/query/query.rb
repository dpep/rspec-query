module RSpec
  module Query
    # One captured query. Patterns match sql_without_comments, so query log tags
    # can't satisfy them.
    Query = Data.define(:sql, :sql_without_comments, :name, :binds, :cached, :operation, :tables, :write_tables, :fingerprint, :backtrace, :batch) do
      def self.from_payload(payload, backtrace: [], batch: false)
        sql = payload[:sql]
        binds = payload[:type_casted_binds]
        binds = binds.call if binds.respond_to?(:call)

        new(
          sql:,
          sql_without_comments: SQL.strip_comments(sql),
          name: payload[:name],
          binds: Array(binds),
          cached: payload[:cached] == true,
          operation: SQL.operation(sql),
          tables: SQL.tables(sql),
          write_tables: SQL.write_tables(sql),
          fingerprint: SQL.fingerprint(sql),
          backtrace:,
          batch:,
        )
      end

      def cached? = cached
      # A write is any statement that writes a table, so a writable CTE in a
      # SELECT is one; operation stays the leading statement, for display.
      def write? = write_tables.any?
      def read? = operation == :select && !write?
      def source = backtrace.first

      # Issued by ActiveRecord's batch iteration (find_each, in_batches), not by app code.
      def batch? = batch

      # The backtrace with re-entered lines dropped, so each level of a recursion
      # (and each repeat of a one-line block) shares one call stack.
      def call_stack = backtrace.uniq

      # writes: only the tables the query writes, not ones it reads in a subquery or join.
      def touches?(table, writes: false)
        (writes ? write_tables : tables).any? { |t| RSpec::Query.same_table?(table, t) }
      end
    end
  end
end
