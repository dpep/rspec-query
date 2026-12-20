module RSpec
  module Query
    # One captured query.
    Query = Data.define(:sql, :name, :binds, :cached, :operation, :tables, :fingerprint, :backtrace) do
      def self.from_payload(payload, backtrace: [])
        sql = payload[:sql]
        binds = payload[:type_casted_binds]
        binds = binds.call if binds.respond_to?(:call)

        new(
          sql:,
          name: payload[:name],
          binds: Array(binds),
          cached: payload[:cached] == true,
          operation: SQL.operation(sql),
          tables: SQL.tables(sql),
          fingerprint: SQL.fingerprint(sql),
          backtrace:,
        )
      end

      def cached? = cached
      def read? = operation == :select
      def write? = %i[insert update delete].include?(operation)
      def source = backtrace.first

      # The backtrace with re-entered lines dropped, so each level of a recursion
      # (and each repeat of a one-line block) shares one call stack.
      def call_stack = backtrace.uniq

      def touches?(table) = tables.any? { |t| RSpec::Query.same_table?(table, t) }
    end
  end
end
