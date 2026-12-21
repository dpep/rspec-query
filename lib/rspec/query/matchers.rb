require_relative "formatter"
require_relative "query_matcher"
require_relative "n_plus_one_matcher"
require_relative "snapshot_matcher"

module RSpec
  module Matchers
    # Asserts the block queries the database. Targets are table names (String or
    # Symbol) or ActiveRecord models; a trailing hash gives per-table counts.
    #
    #   expect { cache.fetch(:user) }.not_to query
    #   expect { User.first }.to query.once
    #   expect { report }.to query.between(2..3).times
    #   expect { checkout }.to query(:users, Order)       # each of these, at least once
    #   expect { checkout }.not_to query(:payments, :refunds)  # none of these
    #   expect { checkout }.to query(users: 1, Order => 2..)
    #   expect { checkout }.to query(Order).matching(/FOR UPDATE/).once
    def query(*targets)
      RSpec::Query::QueryMatcher.new(targets)
    end

    # query, for example groups where `let(:query)` shadows the matcher.
    def make_queries(*targets)
      RSpec::Query::QueryMatcher.new(targets, name: "make_queries")
    end

    # Like query, and no query touches an unlisted table.
    #
    #   expect { checkout }.to only_query(:users, :orders)
    #   expect { checkout }.to only_query(users: 1, orders: 2)
    def only_query(*targets)
      RSpec::Query::QueryMatcher.new(targets, only: true)
    end

    # Like query, counting only inserts, updates and deletes.
    #
    #   expect { profile.show }.not_to write_to_database
    #   expect { checkout }.to write_to_database(orders: 1, payments: 1)
    def write_to_database(*targets)
      RSpec::Query::QueryMatcher.new(targets, writes: true)
    end

    # Asserts the block repeats a read from the same call stack.
    #
    #   expect { get :index }.not_to cause_n_plus_one
    #   expect { get :index }.not_to cause_n_plus_one.on(Post).matching(/user_id/)
    #   expect { get :index }.not_to cause_n_plus_one.except(:comments)  # a known N+1
    def cause_n_plus_one(*targets)
      if targets.any?
        on = targets.map { |target| RSpec::Query::QueryMatcher.literal(RSpec::Query::QueryMatcher.key(target)) }.join(", ")
        raise ArgumentError, "cause_n_plus_one takes no targets; narrow it with on: `cause_n_plus_one.on(#{on})`"
      end

      RSpec::Query::NPlusOneMatcher.new
    end

    # Asserts the block makes the queries recorded in its snapshot file, in
    # order and values aside. A missing file is written, except in CI;
    # UPDATE_QUERY_SNAPSHOTS=1 rewrites it.
    #
    #   expect { checkout }.to match_query_snapshot
    #   expect { refund }.to match_query_snapshot("refund")  # a second snapshot in one example
    def match_query_snapshot(name = nil)
      RSpec::Query::SnapshotMatcher.new(name)
    end

    # Runs the block and returns its RSpec::Query::Queries.
    def capture_queries(&)
      RSpec::Query.capture(&)
    end
  end
end

module RSpec
  module Query
    # Capybara::DSL defines `query` too, and is included into feature and system
    # specs after RSpec::Matchers. Including this after it puts the matcher back.
    module CapybaraQuery
      def query(*targets)
        QueryMatcher.new(targets)
      end
    end
  end
end

RSpec.configure do |config|
  # Only where query would be Capybara's: a user's own helper, let or def wins.
  # By :suite every group has its includes, so the owner is final.
  config.before(:suite) do
    RSpec.world.all_example_groups.each do |group|
      next unless group.method_defined?(:query) && group.instance_method(:query).owner.name == "Capybara::DSL"

      group.include(RSpec::Query::CapybaraQuery)
    end
  end
end
