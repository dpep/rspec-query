RSpec.describe RSpec::Query::QueryMatcher do
  let(:users) { 'SELECT "users".* FROM "users" WHERE "users"."id" = ? LIMIT ?' }
  let(:orders) { 'SELECT "orders".* FROM "orders" WHERE "orders"."user_id" = ?' }
  let(:payments) { 'SELECT "payments".* FROM "payments" WHERE "payments"."order_id" = ?' }
  let(:insert_order) { 'INSERT INTO "orders" ("user_id") VALUES (?)' }
  let(:self_join) { 'SELECT "users".* FROM "users" INNER JOIN "users" "managers" ON "managers"."id" = "users"."manager_id"' }

  describe "query with no targets" do
    it "passes when any query is made" do
      stub_capture(users)
      expect {}.to query
    end

    it "fails when no queries are made" do
      stub_capture
      expect {
        expect {}.to query
      }.to fail_with("expected block to query the database, but no queries were made")
    end

    it "passes not_to when no queries are made" do
      stub_capture
      expect {}.not_to query
    end

    it "lists every query when not_to fails" do
      stub_capture(users, orders)
      expect {
        expect {}.not_to query
      }.to fail_with(<<~MSG.chomp)
        expected block not to query the database, but it made 2 queries
          * #{users}  (users)
          * #{orders}  (orders)
      MSG
    end

    it "counts every query" do
      stub_capture(users, orders)
      expect {}.to query.twice
      expect {}.to query.at_most(2).times
      expect {
        expect {}.to query.once
      }.to fail_including("expected block to query the database exactly 1 time, but it made 2 queries")
    end

    it "counts a range with between, listing the queries on failure" do
      stub_capture(users, orders)
      expect {}.to query.between(2, 3).times
      expect {}.to query(:users).between(0, 1).times
      expect {}.to query.between(2..3).times
      expect {}.to query.between(1...3).times
      expect {
        expect {}.to query.between(3, 5).times
      }.to fail_with(<<~MSG.chomp)
        expected block to query the database 3 to 5 times, but it made 2 queries
          * #{users}  (users)
          * #{orders}  (orders)
      MSG
    end
  end

  describe "query(target)" do
    it "passes when a query touches the table" do
      stub_capture(users, orders)
      expect {}.to query(:orders)
      expect {}.to query("orders")
      expect {}.to query(Order)
    end

    it "treats a model class and its table name the same" do
      stub_capture(orders)
      expect {}.to query(Order).once
      expect {}.not_to query(User)
      expect(query(Order).description).to eq query("orders").description
    end

    it "counts a query once however often it names the table" do
      stub_capture(self_join)
      expect {}.to query(:users).once
    end

    it "fails not_to with the offending query marked" do
      stub_capture(users, payments, insert_order)
      expect {
        expect {}.not_to query(:payments)
      }.to fail_with(<<~MSG.chomp)
        expected block not to query "payments", but 1 of 3 queries did
          - #{users}  (users)
          * #{payments}  (payments)
          - #{insert_order}  (orders)
      MSG
    end

    it "fails when the table isn't touched" do
      stub_capture(users)
      expect {
        expect {}.to query(:orders)
      }.to fail_with(<<~MSG.chomp)
        expected block to query "orders", but it queried "orders" 0 times
          - #{users}  (users)
      MSG
    end

    it "counts queries touching the table" do
      stub_capture(orders, users, orders)
      expect {}.to query(Order).twice
      expect {}.to query(:orders).at_least(1).times
      expect {
        expect {}.to query(:orders).exactly(3).times
      }.to fail_including('expected block to query "orders" exactly 3 times, but it queried "orders" 2 times')
    end
  end

  describe "rspec-mocks' count words" do
    it "are accepted wherever a count is chained" do
      stub_capture(orders, orders, orders)
      expect {}.to query(:orders).thrice
      expect {}.to query(:orders).exactly(:thrice)
      expect {}.to query(:orders).at_least(:twice)
      expect {
        expect {}.to query(:orders).at_most(:once)
      }.to fail_including('expected block to query "orders" at most 1 time')
    end

    it "read as written in a refusal" do
      expect { query.at_least(:once).at_most(3) }.to raise_error(
        ArgumentError, "query already has a count, at_least(:once); use one count: `between(1..3)`",
      )
    end

    it "include time, for a count of one" do
      stub_capture(orders)
      expect {}.to query(:orders).exactly(1).time
    end
  end

  describe "query(t1, t2)" do
    it "passes when each table is touched" do
      stub_capture(users, orders)
      expect {}.to query(:users, Order)
    end

    it "fails when one is missing, with a per-table summary" do
      stub_capture(users)
      expect {
        expect {}.to query(:users, :orders)
      }.to fail_with(<<~MSG.chomp)
        expected block to query "users" and "orders"
          users: 1 (ok)
          orders: 0 (expected at least 1 time)
          - #{users}  (users)
      MSG
    end

    it "fails not_to when only one of them is touched" do
      stub_capture(orders)
      expect {}.not_to query(:payments, :refunds)
      expect {
        expect {}.not_to query(:users, :orders)
      }.to fail_with(<<~MSG.chomp)
        expected block not to query "users" or "orders", but 1 of 1 query did
          * #{orders}  (orders)
      MSG
    end
  end

  describe "query(hash)" do
    it "matches exact and Range counts per table" do
      stub_capture(users, orders, orders)
      expect {}.to query(users: 1, orders: 2)
      expect {}.to query(users: 1, orders: 1..3)
      expect {}.to query(orders: 2..)
      expect {}.to query(payments: 0)
    end

    it "accepts model classes and symbols in one hash" do
      stub_capture(users, orders, orders)
      expect {}.to query(Order => 2, users: 1)
      expect {}.to query({ Order => 2, "users" => 1 })
    end

    it "accepts bare targets before the hash" do
      stub_capture(users, orders, orders)
      expect {}.to query(:users, orders: 2)
      expect(query(:users, orders: 2).description).to eq 'query "users" at least 1 time and "orders" exactly 2 times'
    end

    it "summarizes each table, marking the queries of the ones that failed" do
      stub_capture(users, orders, orders, orders)
      expect {
        expect {}.to query(users: 1, Order => 2)
      }.to fail_with(<<~MSG.chomp)
        expected block to query "users" exactly 1 time and "orders" exactly 2 times
          users: 1 (ok)
          orders: 3 (expected exactly 2 times)
          - #{users}  (users)
          * #{orders}  (orders)
          * #{orders}  (orders)
          * #{orders}  (orders)
      MSG
    end

    it "fails a single-table hash with a sentence" do
      stub_capture(users, users)
      expect {
        expect {}.to query(users: 1)
      }.to fail_including('expected block to query "users" exactly 1 time, but it queried "users" 2 times')
    end

    it "describes ranges in words" do
      expect(query(orders: 1..3).description).to eq 'query "orders" 1 to 3 times'
      expect(query(orders: 1...3).description).to eq 'query "orders" 1 to 2 times'
      expect(query(orders: ..3).description).to eq 'query "orders" at most 3 times'
      expect(query(orders: 0..).description).to eq 'query "orders" any number of times'
      expect(query(orders: 2..2).description).to eq 'query "orders" exactly 2 times'
    end
  end

  describe "only_query" do
    it "passes when exactly the listed tables are touched" do
      stub_capture(users, orders, orders)
      expect {}.to only_query(:users, :orders)
      expect {}.to only_query(users: 1, orders: 2)
      expect {}.to only_query(:orders, users: 0..)
    end

    it "fails on an unlisted table even when every listed count is right" do
      stub_capture(users, orders, payments)
      expect {}.to query(users: 1, orders: 1)
      expect {
        expect {}.to only_query(users: 1, orders: 1)
      }.to fail_with(<<~MSG.chomp)
        expected block to only query "users" exactly 1 time and "orders" exactly 1 time
          users: 1 (ok)
          orders: 1 (ok)
          payments: 1 (not listed)
          - #{users}  (users)
          - #{orders}  (orders)
          * #{payments}  (payments)
      MSG
    end

    it "allows a SELECT with no tables" do
      stub_capture(users, "SELECT 1")
      expect {}.to only_query(:users)
    end

    it "fails on any other statement with no tables" do
      stub_capture(users, "PRAGMA optimize", "VACUUM")
      expect {
        expect {}.to only_query(:users)
      }.to fail_with(<<~MSG.chomp)
        expected block to only query "users"
          users: 1 (ok)
          (no tables): 2 (not listed)
          - #{users}  (users)
          * PRAGMA optimize  (no tables)
          * VACUUM  (no tables)
      MSG
    end

    it "allows a statement with no tables by a listed pattern" do
      stub_capture(users, "VACUUM")
      expect {}.to only_query(:users, /VACUUM/)
    end

    it "takes a count chain for a single table" do
      stub_capture(users, users)
      expect {}.to only_query(:users).twice
    end
  end

  describe "write_to_database" do
    let(:delete_by_subquery) { 'DELETE FROM "posts" WHERE "user_id" IN (SELECT "users"."id" FROM "users")' }

    it "counts only the tables a write writes, not ones it reads" do
      stub_capture(delete_by_subquery)
      expect {}.not_to write_to_database(:users)
      expect {}.to write_to_database(posts: 1, users: 0)
      expect {
        expect {}.to write_to_database(:users)
      }.to fail_with(<<~MSG.chomp)
        expected block to write to "users", but it wrote to "users" 0 times
          - #{delete_by_subquery}  (posts, users)
      MSG
    end

    it "counts only writes" do
      stub_capture(orders, insert_order)
      expect {}.to write_to_database
      expect {}.to write_to_database(:orders).once
      expect {}.to write_to_database(orders: 1)
      expect {}.not_to write_to_database(:users)
    end

    it "fails not_to with the writes marked" do
      stub_capture(orders, insert_order)
      expect {
        expect {}.not_to write_to_database
      }.to fail_with(<<~MSG.chomp)
        expected block not to write to the database, but 1 of 2 queries did
          - #{orders}  (orders)
          * #{insert_order}  (orders)
      MSG
    end

    it "fails when reads happen but no writes" do
      stub_capture(orders)
      expect {
        expect {}.to write_to_database(:orders)
      }.to fail_including('expected block to write to "orders", but it wrote to "orders" 0 times')
    end
  end

  describe "Regexp targets" do
    let(:locked) { 'SELECT "orders".* FROM "orders" WHERE "orders"."id" = ? FOR UPDATE' }
    let(:lock) { "SELECT pg_advisory_lock(?)" }

    it "picks out queries by SQL, wherever a target goes" do
      stub_capture(users, locked, insert_order)
      expect {}.to query(/FOR UPDATE/).once
      expect {}.to query(:users, /FOR UPDATE/)
      expect {}.to query(users: 1, /FOR UPDATE/ => 1)
      expect {}.to write_to_database(/INSERT/)
      expect {}.not_to query(/pg_sleep/)
    end

    it "fails not_to when any one of several targets is hit" do
      stub_capture(users)
      expect {
        expect {}.not_to query(:payments, /LIMIT/)
      }.to fail_with(<<~MSG.chomp)
        expected block not to query "payments" or /LIMIT/, but 1 of 1 query did
          * #{users}  (users)
      MSG
    end

    it "counts a single pattern in a sentence" do
      stub_capture(locked, locked)
      expect {
        expect {}.to query(/FOR UPDATE/).once
      }.to fail_including("expected block to query /FOR UPDATE/ exactly 1 time, but 2 queries matched /FOR UPDATE/")
    end

    it "ignores SQL comments, such as query log tags" do
      tagged = %(SELECT "users".* FROM "users" /*controller:api_posts*/)
      stub_capture(tagged)
      expect {}.not_to query(/posts/)
      expect {}.not_to query(:users).matching(/posts/)
      expect {}.not_to query.matching("api_posts")
      expect {
        expect {}.to only_query(/posts/)
      }.to fail_including("users: 1 (not listed)")
    end

    it "lets only_query allow queries by pattern" do
      stub_capture(users, lock)
      expect {}.to only_query(:users, /pg_advisory/)
    end

    it "fails only_query on a query that's neither a listed table nor a listed pattern" do
      stub_capture(users, lock, payments)
      expect {
        expect {}.to only_query(:users, /pg_advisory/)
      }.to fail_with(<<~MSG.chomp)
        expected block to only query "users" and /pg_advisory/
          users: 1 (ok)
          /pg_advisory/: 1 (ok)
          payments: 1 (not listed)
          - #{users}  (users)
          - #{lock}  (no tables)
          * #{payments}  (payments)
      MSG
    end

    it "refuses duplicates and a count chain across targets" do
      expect { query(/x/, /x/) }.to raise_error(ArgumentError, "/x/ is listed more than once")
      expect { query(:users, /x/).once }.to raise_error(ArgumentError, /e.g. `query\(users: 1, \/x\/ => 1\)`/)
      expect { expect {}.not_to query(/x/ => 1) }.to raise_error(ArgumentError, %r{`not_to query\(/x/\)`})
    end
  end

  describe ".matching" do
    let(:locked) { 'SELECT "orders".* FROM "orders" WHERE "orders"."id" = ? FOR UPDATE' }

    it "narrows by SQL before counting, with a Regexp or a substring" do
      stub_capture(orders, locked, users)
      expect {}.to query(:orders).matching(/FOR UPDATE/).once
      expect {}.to query.matching("FOR UPDATE").once
      expect {}.to query(users: 0, orders: 1).matching(/FOR UPDATE/)
      expect {}.not_to query.matching(/pg_sleep/)
      expect {}.not_to write_to_database.matching(/orders/)
    end

    it "names the narrowing, and counts only matching queries" do
      stub_capture(orders, locked, users)
      expect {
        expect {}.not_to query(:orders).matching(/FOR UPDATE/)
      }.to fail_with(<<~MSG.chomp)
        expected block not to query "orders" matching /FOR UPDATE/, but 1 of 3 queries did
          - #{orders}  (orders)
          * #{locked}  (orders)
          - #{users}  (users)
      MSG

      expect {
        expect {}.to query.matching("FOR UPDATE").twice
      }.to fail_including('expected block to query the database matching "FOR UPDATE" exactly 2 times, but it made 1 matching query')
    end

    it "counts matching queries on a target, naming the narrowing before the count" do
      stub_capture(orders, locked, users)
      expect {
        expect {}.to query(:orders).matching(/FOR UPDATE/).twice
      }.to fail_including('expected block to query "orders" matching /FOR UPDATE/ exactly 2 times, but it made 1 matching query on "orders"')
      expect {
        expect {}.to write_to_database(:orders).matching(/FOR UPDATE/)
      }.to fail_including('expected block to write to "orders" matching /FOR UPDATE/, but it made 0 matching writes to "orders"')
      expect {
        expect {}.to query(/LIMIT/).matching(/FOR UPDATE/)
      }.to fail_including("expected block to query /LIMIT/ matching /FOR UPDATE/, but 0 matching queries matched /LIMIT/")
    end

    it "names the narrowing after several counts" do
      expect(query(users: 1, orders: 2).matching(/x/).description).to eq(
        'query "users" exactly 1 time and "orders" exactly 2 times, counting queries matching /x/',
      )
      expect(query(:users, :orders).matching(/x/).description).to eq 'query "users" and "orders" matching /x/'
    end

    it "is refused under only_query, whose meaning it would blur" do
      expect { only_query(:orders).matching(/FOR UPDATE/) }.to raise_error(ArgumentError, "only_query can't be narrowed with matching; to also allow queries matching a pattern, list it as a target: `only_query(..., /FOR UPDATE/)`")
    end

    it "rejects other patterns" do
      expect { query.matching(:orders) }.to raise_error(ArgumentError, "expected a Regexp or String, got :orders")
    end
  end

  describe "schema-qualified tables" do
    let(:public_users) { 'SELECT * FROM "public"."users"' }
    let(:invoices) { 'SELECT * FROM "invoices"' }

    before do
      stub_const("Invoice", Class.new(ActiveRecord::Base) { self.table_name = "billing.invoices" })
    end

    it "matches a bare target to a qualified table, and a qualified model to a bare one" do
      stub_capture(public_users, invoices)
      expect {}.to query(users: 1, Invoice => 1)
      expect {}.to only_query(:users, Invoice)
      expect {}.not_to query("audit.users")
    end

    it "lets cause_n_plus_one.on match either way" do
      stub_capture(public_users, public_users, invoices, invoices)
      expect {}.to cause_n_plus_one.on(:users)
      expect {}.to cause_n_plus_one.on(Invoice)
      expect {}.not_to cause_n_plus_one.on("audit.users")
    end

    it "fails only_query on a qualified table in another schema" do
      stub_capture('SELECT * FROM "audit"."users"')
      expect {
        expect {}.to only_query("public.users" => 0..)
      }.to fail_including("audit.users: 1 (not listed)")
    end
  end

  describe "make_queries" do
    it "is query, for groups where let(:query) shadows the matcher" do
      stub_capture(users)
      expect {}.to make_queries(users: 1)
      expect {}.not_to make_queries(:orders)
    end

    it "names make_queries in its refusals, as query is shadowed" do
      stub_capture
      expect { make_queries(:users).at_least(1).at_most(3) }.to raise_error(
        ArgumentError, "make_queries already has a count, at_least(1); use one count: `between(1..3)`",
      )
      expect { make_queries(:users, :orders).once }.to raise_error(ArgumentError, /e.g. `make_queries\(users: 1, orders: 1\)`/)
      expect { expect {}.not_to make_queries(users: 1) }.to raise_error(
        ArgumentError, "counts can't be used with not_to; use `not_to make_queries(:users)` to forbid those, or `to` with the counts you expect",
      )
      expect { expect(1).to make_queries }.to raise_error(ArgumentError, "make_queries needs a block: `expect { ... }.to make_queries(...)`")
    end
  end

  describe "the listing" do
    it "shows binds and the call site" do
      stub_capture(build_query(users, binds: [1, 1], backtrace: ["app/models/user.rb:3", "spec/user_spec.rb:9"]))
      expect {
        expect {}.not_to query
      }.to fail_with(<<~MSG.chomp)
        expected block not to query the database, but it made 1 query
          * #{users}  [1, 1]  (users)
              from app/models/user.rb:3
      MSG
    end
  end

  describe "refusals" do
    it "refuses a count under not_to" do
      stub_capture
      expect {
        expect {}.not_to query(:users).once
      }.to raise_error(ArgumentError, "a count (exactly(1)) can't be used with not_to; use `to` with a count, or `not_to` without one")
    end

    it "refuses a hash under not_to and names the form to use" do
      stub_capture
      expect {
        expect {}.not_to query(users: 1, Order => 2)
      }.to raise_error(ArgumentError, /use `not_to query\(:users, :orders\)` to forbid those, or `to` with the counts you expect/)
    end

    it "refuses not_to only_query" do
      stub_capture
      expect {
        expect {}.not_to only_query(:users)
      }.to raise_error(ArgumentError, /only_query can't be used with not_to; use `not_to query\(:table\)`/)
    end

    it "refuses only_query with no tables" do
      expect { only_query }.to raise_error(ArgumentError, /use `not_to query` to forbid every query/)
    end

    it "refuses a count chain across several tables, suggesting the hash" do
      expect { query(:users, Order).twice }.to raise_error(
        ArgumentError, "a count chain applies to one target; put per-target counts in a hash instead, e.g. `query(users: 2, orders: 2)`",
      )
      expect { write_to_database(orders: 1).once }.to raise_error(ArgumentError, /`write_to_database\(orders: 1\)`/)
      expect { query(users: 1).between(2, 3) }.to raise_error(ArgumentError, /`query\(users: 2..3\)`/)
    end

    describe "a chain used twice" do
      it "refuses a second count, suggesting between" do
        expect { query(:users).at_least(3).at_most(5) }.to raise_error(
          ArgumentError, "query already has a count, at_least(3); use one count: `between(3..5)`",
        )
        expect { write_to_database.at_most(5).at_least(3) }.to raise_error(ArgumentError, /use one count: `between\(3..5\)`/)
        expect { query.between(1, 5).at_least(3) }.to raise_error(ArgumentError, "query already has a count, between(1, 5); use one count: `between(3..5)`")
      end

      it "refuses counts that can't both hold" do
        expect { query(:users).once.twice }.to raise_error(ArgumentError, "query already has a count, exactly(1); give it one count")
      end

      it "names the one count when both hold only at one number" do
        expect { query(:users).once.at_most(5) }.to raise_error(ArgumentError, "query already has a count, exactly(1); use one count: `exactly(1)`")
        expect { query.at_least(2).at_most(2) }.to raise_error(ArgumentError, /use one count: `exactly\(2\)`/)
      end

      it "names the stricter bound when both are on the same side" do
        expect { query.at_least(2).at_least(3) }.to raise_error(ArgumentError, "query already has a count, at_least(2); use one count: `at_least(3)`")
        expect { query(:users).at_most(5).at_most(3) }.to raise_error(ArgumentError, "query already has a count, at_most(5); use one count: `at_most(3)`")
      end

      it "refuses before not_to runs the block" do
        ran = false
        expect {
          expect { ran = true }.not_to query(:users).once.twice
        }.to raise_error(ArgumentError, /already has a count/)
        expect(ran).to be false
      end

      it "refuses a second matching, suggesting one Regexp for both" do
        expect { query.matching(/"posts"/).matching("users") }.to raise_error(
          ArgumentError, %q(matching takes one pattern, and this already matches /"posts"/; to require both, use `matching(/(?=.*"posts")(?=.*users)/m)`),
        )
        expect { write_to_database.matching(/a/i).matching(/b/) }.to raise_error(ArgumentError, /`matching\(\/\(\?=\.\*\(\?i-mx:a\)\)\(\?=\.\*b\)\/m\)`/)
      end
    end

    it "refuses a value, asking for a block" do
      expect { expect(User).to query(:users) }.to raise_error(
        ArgumentError, "query needs a block: `expect { ... }.to query(...)`",
      )
      expect { expect(1).not_to write_to_database }.to raise_error(ArgumentError, /write_to_database needs a block/)
    end

    it "rejects bad counts" do
      expect { query.between(3, 2) }.to raise_error(ArgumentError, "between needs a non-empty Range or two non-negative Integers, the smaller first, got 3, 2")
      expect { query.between(-1, 2) }.to raise_error(ArgumentError, /got -1, 2/)
      expect { query.between(3..2) }.to raise_error(ArgumentError, /got 3..2/)
      expect { query.between(2...2) }.to raise_error(ArgumentError, /got 2...2/)
      expect { query.between(2..) }.to raise_error(ArgumentError, /got 2../)
      expect { query.between(2) }.to raise_error(ArgumentError, /got 2/)
      expect { query.exactly("2") }.to raise_error(ArgumentError, /non-negative Integer, got "2"/)
      expect { query.exactly(2..3) }.to raise_error(ArgumentError, "count must be a non-negative Integer, got 2..3; for a range, use `between(2..3)`")
      expect { query.at_least(-1) }.to raise_error(ArgumentError, /non-negative Integer/)
      expect { query.exactly(:many) }.to raise_error(ArgumentError, /non-negative Integer, got :many/)
      expect { query(users: "1") }.to raise_error(ArgumentError, /count for :users .* got "1"/)
      expect { query(users: 1.5..) }.to raise_error(ArgumentError, /count for :users/)
    end

    it "rejects bad targets and duplicates" do
      expect { query(1) }.to raise_error(ArgumentError, /got 1/)
      expect { query(User, :users) }.to raise_error(ArgumentError, '"users" is listed more than once')
    end
  end

  describe "against a real database", :integration do
    around do |example|
      ActiveRecord::Base.transaction do
        example.run
        raise ActiveRecord::Rollback
      end
    end

    let!(:user) { User.create!(name: "Ada") }

    it "counts reads per table" do
      expect { user.orders.to_a }.to query(Order).once
      expect { User.find(user.id).orders.to_a }.to only_query(users: 1, orders: 1)
    end

    it "sees writes" do
      expect { user.orders.create! }.to write_to_database(orders: 1)
      expect { User.where(id: user.id).to_a }.not_to write_to_database
    end

    it "doesn't count a table a write only reads" do
      expect { Post.where(user_id: User.where(name: "u").select(:id)).delete_all }.not_to write_to_database(:users)
      expect {
        expect { Post.where(user_id: User.where(name: "u").select(:id)).delete_all }.to write_to_database(:users)
      }.to fail_including('expected block to write to "users", but it wrote to "users" 0 times')
    end

    it "reports the real SQL on failure" do
      expect {
        expect { User.find(user.id) }.not_to query(User)
      }.to fail_including('expected block not to query "users", but 1 of 1 query did', 'FROM "users"')
    end

    it "returns a Queries from capture_queries" do
      queries = capture_queries { Order.where(user:).to_a }
      expect(queries.tables).to eq ["orders"]
    end
  end
end
