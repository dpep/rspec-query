RSpec.describe RSpec::Query::Queries do
  def query(sql, backtrace: ["app/models/user.rb:1"])
    RSpec::Query::Query.from_payload({ sql:, name: "SQL" }, backtrace:)
  end

  let(:select_users) { query('SELECT * FROM "users"') }
  let(:select_orders) { query('SELECT * FROM "orders" JOIN "users" ON 1') }
  let(:insert_order) { query('INSERT INTO "orders" DEFAULT VALUES') }

  subject(:queries) { described_class.new([select_users, select_orders, insert_order]) }

  it "narrows to reads, writes, and queries touching a table" do
    expect(queries.reads.to_a).to eq [select_users, select_orders]
    expect(queries.writes.to_a).to eq [insert_order]
    expect(queries.touching(Order).to_a).to eq [select_orders, insert_order]
    expect(queries.reads.touching(:users)).to be_a(described_class)
  end

  describe "writes" do
    let(:delete_by_subquery) { query('DELETE FROM "posts" WHERE "user_id" IN (SELECT "id" FROM "users")') }
    let(:writable_cte) { query('WITH u AS (UPDATE "orders" SET "total" = 0 RETURNING "id") SELECT * FROM u') }

    it "are the statements that write a table, whatever their operation" do
      expect(writable_cte).to be_write
      expect(writable_cte).not_to be_read
      expect(writable_cte.operation).to eq :select
      expect(described_class.new([select_users, writable_cte]).writes.to_a).to eq [writable_cte]
    end

    it "touch only the tables they write" do
      writes = described_class.new([delete_by_subquery, insert_order]).writes

      expect(writes.touching(:posts).to_a).to eq [delete_by_subquery]
      expect(writes.touching(:users)).to be_empty
      expect(writes.select(&:write?).touching(:users)).to be_empty
      expect(writes.tables).to eq %w[posts orders]
      expect(described_class.new([delete_by_subquery]).touching(:users).to_a).to eq [delete_by_subquery]
    end
  end

  it "matches a schema-qualified table against its bare name, either way round" do
    qualified = query('SELECT * FROM "public"."users"')
    queries = described_class.new([qualified, select_orders, query('SELECT * FROM "audit"."users"')])

    expect(queries.touching(:users).to_a).to eq [qualified, select_orders, queries[2]]
    expect(queries.touching("public.users").to_a).to eq [qualified, select_orders]
  end

  it "narrows with select, filter and reject, which chain" do
    expect(queries.select(&:read?).touching(:orders).to_a).to eq [select_orders]
    expect(queries.filter(&:write?)).to be_a(described_class)
    expect(queries.reject(&:read?).to_a).to eq [insert_order]
  end

  it "has a last" do
    expect(queries.last).to eq insert_order
    expect(queries.last(2)).to eq [select_orders, insert_order]
  end

  describe "#matching" do
    it "narrows by a Regexp on the SQL" do
      expect(queries.matching(/\AINSERT/).to_a).to eq [insert_order]
      expect(queries.reads.matching(/JOIN/)).to be_a(described_class)
    end

    it "narrows by a literal substring, not a pattern" do
      expect(queries.matching('JOIN "users"').to_a).to eq [select_orders]
      expect(queries.matching("SELECT .")).to be_empty
    end

    it "ignores SQL comments" do
      tagged = described_class.new([query(%(SELECT 1 /*controller:users*/ -- orders\n))])
      expect(tagged.matching(/users|orders/)).to be_empty
      expect(tagged.matching("controller")).to be_empty
    end

    it "rejects anything else" do
      expect { queries.matching(:users) }.to raise_error(ArgumentError, /got :users/)
    end
  end

  it "lists unique tables" do
    expect(queries.tables).to eq %w[users orders]
  end

  describe "#n_plus_ones" do
    it "groups reads repeated from the same call stack" do
      queries = RSpec::Query.capture do
        3.times { User.where(id: 1).first }
        Order.count
      end

      groups = queries.n_plus_ones
      expect(groups.size).to eq 1
      expect(groups.first).to be_a(described_class)
      expect(groups.first.size).to eq 3
      expect(groups.first.tables).to eq ["users"]
    end

    it "ignores the same query from different call sites" do
      queries = RSpec::Query.capture do
        User.where(id: 1).first
        User.where(id: 1).first
      end

      expect(queries.n_plus_ones).to be_empty
    end

    it "keys on the whole stack, so one helper line called from two places is not grouped" do
      helper = -> { User.where(id: 1).first }
      queries = RSpec::Query.capture do
        helper.call
        helper.call
      end

      expect(queries.map(&:source).uniq.size).to eq 1
      expect(queries.n_plus_ones).to be_empty
    end

    describe "through recursion, whose stack grows each level" do
      def load_chain(depth)
        User.where(id: 1).first
        load_chain(depth - 1) if depth > 0
      end

      def ping(depth)
        User.where(id: 1).first
        pong(depth - 1) if depth > 0
      end

      def pong(depth)
        ping(depth)
      end

      it "groups the levels whose stacks differ only by re-entered lines" do
        queries = RSpec::Query.capture { load_chain(4) }
        expect(queries.n_plus_ones.map(&:size)).to eq [4]
      end

      it "groups mutual recursion too" do
        queries = RSpec::Query.capture { ping(4) }
        expect(queries.n_plus_ones.map(&:size)).to eq [4]
      end
    end

    it "groups queries without app frames by fingerprint alone" do
      queries = described_class.new(Array.new(2) { query('SELECT * FROM "users"', backtrace: []) })

      expect(queries.n_plus_ones.map(&:size)).to eq [2]
    end

    it "ignores repeated writes" do
      queries = described_class.new([insert_order, insert_order])

      expect(queries.n_plus_ones).to be_empty
    end
  end
end
