RSpec.describe RSpec::Query do
  describe ".same_table?" do
    it "matches equal names, or a qualified name's last segment against a bare name" do
      expect(described_class.same_table?("users", "users")).to be true
      expect(described_class.same_table?("users", "public.users")).to be true
      expect(described_class.same_table?("billing.invoices", "invoices")).to be true
      expect(described_class.same_table?("public.users", "public.users")).to be true
    end

    it "doesn't match different schemas, or a bare name against a schema" do
      expect(described_class.same_table?("public.users", "audit.users")).to be false
      expect(described_class.same_table?("users", "public.orders")).to be false
      expect(described_class.same_table?("public", "public.users")).to be false
    end
  end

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

    it "takes an STI base class as its table" do
      expect(described_class.table_name(Vehicle)).to eq "vehicles"
      expect { Truck.count }.to query(Vehicle)
    end

    it "refuses an STI subclass, whose queries can't be told from its siblings'" do
      expect { described_class.table_name(Car) }.to raise_error(
        ArgumentError, 'Car shares the "vehicles" table with the rest of its STI hierarchy, ' \
                       "so its queries can't be told apart; target :vehicles instead",
      )
      expect { expect { Truck.count }.to query(Car) }.to raise_error(ArgumentError, /Car shares/)
    end

    it "rejects anything else" do
      expect { described_class.table_name(1) }.to raise_error(ArgumentError, /got 1/)
      expect { described_class.table_name(String) }.to raise_error(ArgumentError, /got String/)
    end
  end
end

RSpec.describe "RSpec::Query.ignore between examples", order: :defined do
  it "can be changed inside an example" do
    RSpec::Query.ignore << /leak/
    expect(RSpec::Query.ignore).to include(/leak/)
  end

  it "is restored after it" do
    expect(RSpec::Query.ignore).to eq %i[schema transaction cached]
  end
end

RSpec.describe "RSpec::Query.ignore between groups", order: :defined do
  context "when a group changes it in before(:context)" do
    before(:context) { RSpec::Query.ignore << /group/ }

    it "applies to the group's examples" do
      expect(RSpec::Query.ignore).to include(/group/)
    end

    context "and a nested group changes it too" do
      before(:context) { RSpec::Query.ignore << /nested/ }

      it "applies both" do
        expect(RSpec::Query.ignore).to include(/group/, /nested/)
      end
    end

    context "and a later nested group runs" do
      it "has the group's change, not its sibling's" do
        expect(RSpec::Query.ignore).to include(/group/)
        expect(RSpec::Query.ignore).not_to include(/nested/)
      end
    end
  end

  context "when a later group runs" do
    it "is restored" do
      expect(RSpec::Query.ignore).to eq %i[schema transaction cached]
    end
  end
end
