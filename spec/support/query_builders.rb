require "rspec/matchers/fail_matchers"
require "rspec/query/matchers"

# Hand-built queries, so matcher specs don't depend on capture or a database.
module QueryBuilders
  def build_query(sql, binds: [], backtrace: [])
    RSpec::Query::Query.from_payload({ sql:, name: "SQL", type_casted_binds: binds }, backtrace:)
  end

  # Makes RSpec::Query.capture run its block and return these queries.
  # Each item is a SQL String or a built Query.
  def stub_capture(*items)
    queries = RSpec::Query::Queries.new(items.map { |item| item.is_a?(String) ? build_query(item) : item })
    allow(RSpec::Query).to receive(:capture) do |&block|
      block.call
      queries
    end
    queries
  end

  # Capture and n_plus_ones land in lane B; until then the integration set skips.
  def skip_unless_capture
    RSpec::Query::Capture.call {}
  rescue NotImplementedError
    skip "needs Capture (lane B)"
  end
end

RSpec.configure do |config|
  config.include QueryBuilders
  config.include RSpec::Matchers::FailMatchers
end
