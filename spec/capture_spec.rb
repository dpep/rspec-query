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
      cached?: false,
    )
  end

  it "records type-cast binds" do
    skip "adapter inlines binds" unless User.connection.prepared_statements

    expect(capture { User.where(name: "a").to_a }.first.binds).to eq ["a"]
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

    it "skips this gem's own frames, such as a matcher's, after the working directory is stripped" do
      # a stand-in for a matcher in lib/rspec/query that runs the user's block
      wrapper = eval("->(&block) { block.call }", binding, "#{described_class::LIB_DIR}rspec/query/wrapper.rb", 1) # rubocop:disable Security/Eval

      line = __LINE__ + 1
      query = capture { wrapper.call { User.count } }.first

      expect(query.backtrace).to include("spec/capture_spec.rb:#{line}")
      expect(query.backtrace).to all(start_with("spec/"))
    end
  end

  describe ".clean" do
    it "drops gem executables installed under the working directory, as with vendor/bundle" do
      stub_const("#{described_class}::BIN_DIRS", ["#{Dir.pwd}/vendor/bundle/bin/"])

      frames = ["#{Dir.pwd}/spec/x_spec.rb:1", "#{Dir.pwd}/vendor/bundle/bin/rspec:25"]

      expect(described_class.clean(frames)).to eq ["spec/x_spec.rb:1"]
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

    it "counts query cache hits when :cached is removed" do
      RSpec::Query.ignore.delete(:cached)
      queries = User.cache { capture { 2.times { User.where(id: 1).first } } }

      expect(queries.map(&:cached?)).to eq [false, true]
    end

    it "records a cache hit's binds, which arrive as a lambda" do
      skip "adapter inlines binds" unless User.connection.prepared_statements

      RSpec::Query.ignore.delete(:cached)
      queries = User.cache { capture { 2.times { User.where(id: 1).first } } }

      expect(queries.map(&:binds)).to eq [[1, 1], [1, 1]]
    end

    it "drops queries whose SQL matches a Regexp" do
      RSpec::Query.ignore << /orders/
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
