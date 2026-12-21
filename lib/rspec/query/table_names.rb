module RSpec
  module Query
    # Refuses table names that can't match a query, so `not_to query("INSERT INTO")`
    # doesn't pass on SQL.
    module TableNames
      SQL_ONLY = /[\s()*]|\A(?:SELECT|INSERT|UPDATE|DELETE|TRUNCATE|MERGE|REPLACE|CREATE|ALTER|DROP)\z/i

      module_function

      # Strings that are SQL rather than a name.
      def refuse_sql!(name)
        return unless name.match?(SQL_ONLY)

        # escape also escapes spaces, which only matters under /x
        pattern = Regexp.new(Regexp.escape(name).gsub("\\ ", " "))
        raise ArgumentError, "#{name.inspect} isn't a table name; to match SQL, use a Regexp, #{pattern.inspect}, " \
                             "or `.matching(#{name.inspect})`"
      end
    end
  end
end
