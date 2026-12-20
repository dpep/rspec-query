RSpec.describe "queries from other threads" do
  # The example's own connection, used from another thread: sqlite's in-memory
  # tables exist only on the connection that made them.
  def in_thread(sql = nil, &block)
    connection = User.connection
    Thread.new { block ? block.call(connection) : connection.select_all(sql) }.join
  end

  let(:users) { 'SELECT * FROM "users" WHERE "id" = 1' }

  it "records the thread each query ran on" do
    other = nil
    queries = capture_queries do
      User.count
      in_thread { |connection| other = Thread.current; connection.select_all(users) }
    end

    expect(queries.map(&:thread)).to eq [Thread.current, other]
  end

  it "are marked in the listing" do
    expect {
      expect { User.count; in_thread('SELECT COUNT(*) FROM "orders"') }.not_to query
    }.to fail_including(
      %{* SELECT COUNT(*) FROM "users"  (users @primary)\n},
      %{* SELECT COUNT(*) FROM "orders"  (orders @primary)  (other thread)\n},
    )
  end

  describe "N+1" do
    # Rails' executor wraps each request and job; this stands in for Rails.application.executor
    let(:executor) { Class.new(ActiveSupport::Executor) }

    it "isn't counted across executor runs, as when a server thread serves two page loads" do
      expect { 2.times { executor.wrap { User.where(id: 1).first } } }.not_to cause_n_plus_one
      expect { in_thread { |connection| 2.times { executor.wrap { connection.select_all(users) } } } }.not_to cause_n_plus_one
    end

    it "is caught inside one run" do
      expect { executor.wrap { 2.times { User.where(id: 1).first } } }.to cause_n_plus_one
      expect { in_thread { |connection| executor.wrap { 2.times { connection.select_all(users) } } } }.to cause_n_plus_one
    end

    it "is caught across threads outside any run, as when work fans out" do
      expect { 2.times { in_thread(users) } }.to cause_n_plus_one
    end
  end
end
