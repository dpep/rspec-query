RSpec.describe RSpec::Query::TableNames do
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
