require "active_record"
require "rspec/expectations"

require_relative "query/version"
require_relative "query/sql"
require_relative "query/query"
require_relative "query/queries"
require_relative "query/capture"
require_relative "query/matchers"

module RSpec
  module Query
    @ignore = %i[schema transaction cached]

    class << self
      # Queries that don't count: :schema, :transaction, :cached, or a Regexp
      # matched against the SQL. Mutate it in place.
      attr_reader :ignore

      def capture(&block)
        Capture.call(&block)
      end

      # A String or Symbol table name, or an ActiveRecord model class.
      def table_name(target)
        case target
        when String, Symbol
          target.to_s
        when Class
          unless target < ActiveRecord::Base
            raise ArgumentError, "expected a table name or ActiveRecord model, got #{target}"
          end

          target.table_name
        else
          raise ArgumentError, "expected a table name or ActiveRecord model, got #{target.inspect}"
        end
      end
    end
  end
end
