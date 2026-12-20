RSpec.describe RSpec::Query::Capture do
  def capture(&) = RSpec::Query.capture(&)

  it "returns the queries the block made" do
    queries = capture { User.where(name: "a").to_a }

    expect(queries).to be_a(RSpec::Query::Queries)
    expect(queries.size).to eq 1
    expect(queries.first).to have_attributes(
      name: "User Load",
      operation: :select,
      tables: ["users"],
      binds: ["a"],
      cached?: false,
    )
  end

  it "captures nothing for a block without queries" do
    expect(capture { 1 + 1 }).to be_empty
  end

  describe "call site" do
    it "is the spec line that issued the query" do
      line = __LINE__ + 1
      query = capture { User.count }.first

      expect(query.source).to eq "spec/capture_spec.rb:#{line}"
    end

    it "keeps only app frames, relative to the working directory" do
      backtrace = capture { User.count }.first.backtrace

      expect(backtrace).not_to be_empty
      expect(backtrace).to all(start_with("spec/"))
    end

    it "excludes this gem's own frames" do
      expect(described_class::CLEANER.clean(["#{described_class::LIB_DIR}rspec/query/capture.rb:1"])).to eq []
    end
  end

  describe "ignore" do
    it "drops schema queries by default" do
      expect(capture { User.connection.columns("users") }).to be_empty

      RSpec::Query.ignore.delete(:schema)
      expect(capture { User.connection.columns("users") }.map(&:name)).to include("SCHEMA")
    end

    it "drops transaction statements by default" do
      expect(capture { User.transaction { User.count } }.map(&:name)).to eq ["User Count"]

      RSpec::Query.ignore.delete(:transaction)
      names = capture { User.transaction { User.count } }.map(&:name)
      expect(names).to eq ["TRANSACTION", "User Count", "TRANSACTION"]
    end

    it "drops query cache hits by default" do
      queries = User.cache { capture { 2.times { User.where(id: 1).first } } }
      expect(queries.size).to eq 1
    end

    it "counts query cache hits, with their binds, when :cached is removed" do
      RSpec::Query.ignore.delete(:cached)
      queries = User.cache { capture { 2.times { User.where(id: 1).first } } }

      expect(queries.map(&:cached?)).to eq [false, true]
      expect(queries.map(&:binds)).to eq [[1, 1], [1, 1]]
    end

    it "drops queries whose SQL matches a Regexp" do
      RSpec::Query.ignore << /"orders"/
      queries = capture do
        User.count
        Order.count
      end

      expect(queries.tables).to eq ["users"]
    end

    it "rejects anything else, before running the block" do
      RSpec::Query.ignore << "orders"
      ran = false

      expect { capture { ran = true } }.to raise_error(ArgumentError, /got "orders"/)
      expect(ran).to be false
    end
  end

  context "inside a transaction opened before the block" do
    # what transactional fixtures and DatabaseCleaner do: a lazy BEGIN that
    # fires on the first query
    around do |example|
      User.transaction(joinable: false) do
        example.run
        raise ActiveRecord::Rollback
      end
    end

    it "excludes the pending BEGIN even when transactions are counted" do
      RSpec::Query.ignore.delete(:transaction)

      expect(capture { User.count }.map(&:name)).to eq ["User Count"]
    end

    it "counts the block's own savepoints when transactions are counted" do
      RSpec::Query.ignore.delete(:transaction)
      queries = capture { User.create!(name: "a") }

      expect(queries.map(&:sql)).to include(/\ASAVEPOINT/, /\AINSERT/, /\ARELEASE/)
    end
  end

  it "captures queries from other threads" do
    queries = capture do
      Thread.new { User.connection_pool.with_connection { |c| c.select_value("SELECT 1") } }.join
    end

    expect(queries.map(&:sql)).to eq ["SELECT 1"]
  end

  it "keeps nested captures separate" do
    inner = nil
    outer = capture do
      User.count
      inner = capture { Order.count }
    end

    expect(outer.tables).to eq %w[users orders]
    expect(inner.tables).to eq ["orders"]
  end

  it "propagates the block's exception and unsubscribes" do
    listeners = -> { ActiveSupport::Notifications.notifier.listeners_for("sql.active_record").size }
    before = listeners.call

    expect { capture { raise "boom" } }.to raise_error("boom")
    expect(listeners.call).to eq before
  end
end
