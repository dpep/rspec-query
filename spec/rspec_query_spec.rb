RSpec.describe RSpec::Query do
  describe ".table_name" do
    it "accepts strings, symbols, and models" do
      expect(described_class.table_name("users")).to eq "users"
      expect(described_class.table_name(:users)).to eq "users"
      expect(described_class.table_name(User)).to eq "users"
    end

    it "rejects anything else" do
      expect { described_class.table_name(1) }.to raise_error(ArgumentError, /got 1/)
      expect { described_class.table_name(String) }.to raise_error(ArgumentError, /got String/)
    end
  end
end
