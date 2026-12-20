require "active_record"
require "rspec/core"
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
          return target.to_s unless target.empty?
        when Class
          return model_table_name(target) if target < ActiveRecord::Base
        end

        raise ArgumentError, "expected a table name or ActiveRecord model, got #{target.inspect}"
      end

      # Whether a target's table and a query's table are the same: equal, or one
      # side schema-qualified and its last segment the other's bare name.
      # Every table comparison goes through here.
      def same_table?(a, b)
        return true if a == b
        return false if a.include?(".") == b.include?(".")

        qualified, bare = a.include?(".") ? [a, b] : [b, a]
        qualified.split(".").last == bare
      end

      private

      def model_table_name(model)
        table = model.table_name
        raise ArgumentError, "#{model} has no table; target a model with a table, or a table name" if table.to_s.empty?

        # the STI type is a bind, so a query on Car looks like a query on Truck
        if model.base_class != model && model.base_class.table_name == table
          raise ArgumentError, "#{model} shares the #{table.inspect} table with the rest of its STI hierarchy, " \
                               "so its queries can't be told apart; target #{table.to_sym.inspect} instead"
        end

        table
      end
    end
  end
end

RSpec.configure do |config|
  # A change to RSpec::Query.ignore inside an example stays in that example;
  # one made at load time, in spec_helper, applies to every example.
  config.around do |example|
    ignore = RSpec::Query.ignore.dup
    example.run
  ensure
    RSpec::Query.ignore.replace(ignore)
  end
end
