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

    it "keeps only app frames, relative to the project root" do
      backtrace = capture { User.count }.first.backtrace

      expect(backtrace).not_to be_empty
      expect(backtrace).to all(start_with("spec/"))
    end

    it "is the same line when the block changes directory" do
      line = __LINE__ + 1
      queries = capture { [Dir.pwd, "/"].each { |dir| Dir.chdir(dir) { User.count } } }

      expect(queries.map(&:source)).to eq ["spec/capture_spec.rb:#{line}"] * 2
    end

    it "survives a deleted working directory" do
      home = Dir.pwd
      Dir.chdir(Dir.mktmpdir)
      Dir.rmdir(Dir.pwd)
      line = __LINE__ + 1
      query = capture { User.count }.first

      expect(query.source).to eq "spec/capture_spec.rb:#{line}"
    ensure
      Dir.chdir(home)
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

  describe ".project_root" do
    it "is the nearest directory, from the given one up, that holds spec/" do
      expect(described_class.project_root("#{Dir.pwd}/lib/rspec/query")).to eq File.realpath(Dir.pwd)
    end

    it "is the given directory when none above it holds spec/" do
      Dir.mktmpdir do |dir|
        expect(described_class.project_root(dir)).to eq File.realpath(dir)
      end
    end
  end

  describe ".clean" do
    it "resolves symlinks before taking the path relative to the root" do
      Dir.mktmpdir do |dir|
        File.symlink(described_class::ROOT, "#{dir}/link")

        expect(described_class.clean(["#{dir}/link/spec/capture_spec.rb:1"])).to eq ["spec/capture_spec.rb:1"]
      end
    end

    it "resolves a relative frame against the launch directory, not the current one" do
      expect(Dir.chdir("/") { described_class.clean(["spec/../spec/capture_spec.rb:1"]) }).to eq ["spec/capture_spec.rb:1"]
    end

    it "leaves frames outside the root absolute" do
      Dir.mktmpdir do |dir|
        File.write("#{dir}/x.rb", "")
        frame = "#{File.realpath(dir)}/x.rb:1"

        expect(described_class.clean([frame])).to eq [frame]
      end
    end

    it "drops installed gems outside Gem.path, as in a standalone bundle, but not an app's own gems/ dir" do
      root = described_class::ROOT
      frames = [
        "#{root}/vendor/bundle/ruby/3.4.0/gems/activesupport-8.1.4.1/lib/active_support/notifications/fanout.rb:136",
        "#{root}/gems/billing/lib/billing.rb:3",
        "#{root}/app/models/finder.rb:3",
      ]

      expect(described_class.clean(frames)).to eq ["gems/billing/lib/billing.rb:3", "app/models/finder.rb:3"]
    end

    describe "launcher frames, outward of RSpec's runner" do
      let(:root) { described_class::ROOT }
      let(:rspec_core) { File.dirname(RSpec::Core::Runner.method(:run).source_location.first) }

      it "drops them wherever they live: an app binstub, or a gem bin dir" do
        frames = [
          "#{root}/spec/x_spec.rb:1",
          "#{rspec_core}/example.rb:263",
          "#{root}/spec/support/around.rb:3",
          "#{rspec_core}/runner.rb:45",
          "#{root}/bin/rspec:16",
          "/home/me/.gem/ruby/3.4.0/bin/rspec:25",
        ]

        expect(described_class.clean(frames)).to eq ["spec/x_spec.rb:1", "spec/support/around.rb:3"]
      end

      it "keeps every frame of a stack RSpec isn't on, such as a server thread's" do
        frames = ["#{root}/app/views/index.html.erb:2", "#{root}/bin/server:4"]

        expect(described_class.clean(frames)).to eq ["app/views/index.html.erb:2", "bin/server:4"]
      end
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
