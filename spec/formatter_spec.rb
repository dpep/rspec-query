RSpec.describe RSpec::Query::Formatter do
  let(:users) { build_query('SELECT * FROM "users" WHERE "id" = ?', binds: [7], backtrace: ["app/a.rb:1", "app/b.rb:2", "app/b.rb:2"]) }
  let(:none) { build_query("SELECT 1") }

  describe ".list" do
    it "shows each query with its binds, tables and source, marking the given ones" do
      expect(described_class.list([users, none], marked: [users])).to eq <<~LIST.chomp
        * SELECT * FROM "users" WHERE "id" = ?  [7]  (users)
            from app/a.rb:1
        - SELECT 1  (no tables)
      LIST
        .gsub(/^/, "  ")
    end

    it "is empty for no queries" do
      expect(described_class.list([])).to eq ""
    end
  end

  describe ".group" do
    it "shows the count, fingerprint and full call site" do
      expect(described_class.group([users, users])).to eq <<~GROUP.chomp
        2x SELECT * FROM "users" WHERE "id" = ?
            from app/a.rb:1
                 app/b.rb:2
      GROUP
        .gsub(/^/, "  ")
    end
  end

  describe "Queries#inspect" do
    it "lists the queries, so a failing expect(queries) is readable" do
      expect(RSpec::Query::Queries.new([none]).inspect).to eq "#<RSpec::Query::Queries size=1>\n  - SELECT 1  (no tables)"
      expect(RSpec::Query::Queries.new.inspect).to eq "#<RSpec::Query::Queries size=0>"
    end
  end
end
