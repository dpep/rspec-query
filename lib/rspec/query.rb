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

module RSpec
  module Query
    # Saves RSpec::Query.ignore when a group starts and restores it when it finishes.
    class IgnoreScope
      def initialize
        @saved = []
      end

      def example_group_started(_notification)
        @saved.push(RSpec::Query.ignore.dup)
      end

      def example_group_finished(_notification)
        RSpec::Query.ignore.replace(@saved.pop)
      end
    end
  end
end

RSpec.configure do |config|
  # A change to RSpec::Query.ignore lasts for the scope that made it: an
  # example, a group's before(:context), or, at load time, the whole suite.
  # Config :context hooks run for top-level groups only; the reporter's group
  # events wrap every group's hooks, nested groups included.
  config.before(:suite) do
    config.reporter.register_listener(RSpec::Query::IgnoreScope.new, :example_group_started, :example_group_finished)
  end

  config.around do |example|
    ignore = RSpec::Query.ignore.dup
    example.run
  ensure
    RSpec::Query.ignore.replace(ignore)
  end
end
