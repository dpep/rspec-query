RSpec.describe RSpec::Query do
  describe ".table_name" do
    it "accepts strings, symbols, and models" do
      expect(described_class.table_name("users")).to eq "users"
      expect(described_class.table_name(:users)).to eq "users"
      expect(described_class.table_name(User)).to eq "users"
    end

    it "refuses a model with no table, so not_to can't pass vacuously" do
      expect { described_class.table_name(ApplicationRecord) }.to raise_error(
        ArgumentError, "ApplicationRecord has no table; target a model with a table, or a table name",
      )
      expect { expect { User.first }.not_to query(ApplicationRecord) }.to raise_error(ArgumentError, /ApplicationRecord has no table/)
      expect { described_class.table_name("") }.to raise_error(ArgumentError, 'expected a table name or ActiveRecord model, got ""')
    end

    it "rejects anything else" do
      expect { described_class.table_name(1) }.to raise_error(ArgumentError, /got 1/)
      expect { described_class.table_name(String) }.to raise_error(ArgumentError, /got String/)
    end
  end
end
