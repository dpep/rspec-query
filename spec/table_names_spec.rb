RSpec.describe RSpec::Query::TableNames do
  let(:connection) { ActiveRecord::Base.connection }
  let(:animals) { AnimalsRecord.connection }

  # RSpec::Query remembers names it has seen as tables, so no example creates "order"
  def with_table(name, on: connection)
    on.create_table(name)
    yield
  ensure
    on.drop_table(name)
  end

  describe "a near miss of a real table" do
    {
      "query" => -> { expect { User.first }.not_to query(:order) },
      "query, when nothing ran" => -> { expect {}.not_to query(:order) },
      "query with a positive expectation" => -> { expect { User.first }.to query(:order) },
      "query with several targets" => -> { expect { User.first }.to query(:users, :order) },
      "a hash key" => -> { expect { User.first }.to query(users: 1, order: 0) },
      "make_queries" => -> { expect { User.first }.not_to make_queries("order") },
      "only_query" => -> { expect { User.first }.to only_query(:users, order: 0..) },
      "write_to_database" => -> { expect { User.first }.not_to write_to_database(:order) },
      "cause_n_plus_one.on" => -> { expect { User.first }.not_to cause_n_plus_one.on(:order) },
      "cause_n_plus_one.except" => -> { expect { User.first }.not_to cause_n_plus_one.except(:order) },
      "touching" => -> { capture_queries { User.first }.touching(:order) },
    }.each do |label, assertion|
      it "is refused by #{label}" do
        expect { instance_exec(&assertion) }.to raise_error(ArgumentError, /there's no "order" table; did you mean :orders\?/)
      end
    end

    it "says how to target the name anyway, and that works" do
      expect { expect {}.not_to query(:paymnets) }.to raise_error(
        ArgumentError, %q(there's no "paymnets" table; did you mean :payments? To target "paymnets" anyway, use a Regexp: /\bpaymnets\b/),
      )
      expect { User.first }.not_to query(/\bpaymnets\b/)
    end

    it "catches a singular that's spelled nothing like its plural" do
      with_table(:people) do
        expect { expect {}.not_to query(:person) }.to raise_error(ArgumentError, /did you mean :people\?/)
      end
    end
  end

  describe "a name that isn't refused" do
    it "is close to no table, such as one that was dropped" do
      expect { User.first }.not_to query(:invoices, :legacy_orders, :order_items, :orders_v2, :users_old)
    end

    it "is schema-qualified" do
      expect { User.first }.not_to query("billing.order")
    end

    it "belongs to a table created mid-suite" do
      expect {}.not_to query(:orders)
      with_table(:payment) { expect {}.not_to query(:payment) }
    end

    it "was queried, as a temp table no list shows can be" do
      stub_capture('SELECT * FROM "user"')
      expect {}.to query(:user)
    end

    it "belongs to a table in another database" do
      with_table(:user, on: animals) { expect {}.not_to query(:user) }
    end
  end

  describe "when the tables can't all be listed" do
    it "skips the check rather than open a connection to an unused database" do
      pool = AnimalsRecord.connection_pool
      allow(pool).to receive_messages(active_connection?: nil, connections: [])
      expect(pool).not_to receive(:with_connection)

      expect { User.first }.not_to query(:order)
    end

    it "skips the check rather than wait for a connection another thread holds" do
      pool = AnimalsRecord.connection_pool
      animals
      pool.release_connection
      held, done = Queue.new, Queue.new
      other = Thread.new { pool.with_connection { held << true; done.pop } }
      held.pop

      expect(pool).not_to receive(:with_connection)
      expect { User.first }.not_to query(:order)
    ensure
      done << true
      other.join
      AnimalsRecord.connection
    end

    it "skips the check while a configured database has no connection class loaded" do
      configs = ActiveRecord::Base.configurations.configurations
      reports = ActiveRecord::DatabaseConfigurations::HashConfig.new(configs.first.env_name, "reports", { adapter: "sqlite3" })
      allow(ActiveRecord::Base).to receive(:configurations).and_return(ActiveRecord::DatabaseConfigurations.new([*configs, reports]))

      expect { User.first }.not_to query(:order)
    end

    it "skips the check when listing fails" do
      allow(connection).to receive(:data_sources).and_raise(ActiveRecord::StatementInvalid)

      expect { User.first }.not_to query(:order)
    end
  end

  it "isn't counted by a matcher around it, even one counting schema queries" do
    RSpec::Query.ignore.delete(:schema)
    User.first

    # the first matcher runs inside the second's block
    expect { User.first }.to query(:users, unlisted: 0).and query.once
  end

  it "lists tables only for a name it hasn't seen in the database" do
    expect {}.not_to query(:orders, :payments)
    expect(connection).not_to receive(:data_sources)

    expect {}.not_to query(:orders, :payments)
  end

  it "checks on a connection the thread no longer leases, as after a request" do
    ActiveRecord::Base.connection_pool.release_connection

    expect { expect {}.not_to query(:order) }.to raise_error(ArgumentError, /did you mean :orders/)
  ensure
    ActiveRecord::Base.connection
  end

  it "keeps an open transaction and its data" do
    ActiveRecord::Base.transaction do
      User.create!(name: "kept")
      expect { expect {}.not_to query(:order) }.to raise_error(ArgumentError)

      expect(connection.open_transactions).to eq 1
      expect(User.where(name: "kept")).to exist
      raise ActiveRecord::Rollback
    end
  end

  if ActiveRecord::Base.connection.adapter_name == "PostgreSQL"
    describe "on postgres" do
      around do |example|
        ActiveRecord::Base.transaction do
          example.run
          raise ActiveRecord::Rollback
        end
      end

      it "allows a bare name that's a table in another schema" do
        connection.execute('CREATE SCHEMA billing; CREATE TABLE billing."order" (id int)')

        expect {}.not_to query(:order)
      end

      it "skips the check in an aborted transaction, which stays recoverable" do
        user = User.create!
        connection.transaction(requires_new: true) do
          expect { connection.execute("SELECT 1/0") }.to raise_error(ActiveRecord::StatementInvalid)
          expect {}.not_to query(:order)
          raise ActiveRecord::Rollback
        end

        expect(User.where(id: user.id)).to exist
      end
    end
  end

  describe "a string that's SQL, not a name" do
    ["INSERT INTO", "COUNT(id)", "*", "DELETE", :update].each do |target|
      it "refuses #{target.inspect}" do
        expect { query(target) }.to raise_error(ArgumentError, /#{Regexp.escape(target.to_s.inspect)} isn't a table name/)
      end
    end

    it "points to a Regexp or matching" do
      expect { cause_n_plus_one.on("INSERT INTO") }.to raise_error(
        ArgumentError, %q("INSERT INTO" isn't a table name; to match SQL, use a Regexp, /INSERT INTO/, or `.matching("INSERT INTO")`),
      )
    end
  end
end
