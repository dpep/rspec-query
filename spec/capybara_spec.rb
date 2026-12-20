# A stand-in for Capybara::DSL, which capybara/rspec includes into feature
# specs (rspec-rails, into system specs), after RSpec::Matchers.
module FakeCapybaraDSL
  def query(*) = raise(NoMethodError, "Capybara's query")
end

RSpec.configure do |config|
  config.include FakeCapybaraDSL, type: :feature
  config.include FakeCapybaraDSL, type: :system
end

%i[feature system].each do |type|
  RSpec.describe "query in a #{type} spec", type: do
    it "is the matcher, not Capybara's" do
      expect { User.first }.to query(:users).once
    end

    context "with let(:query)" do
      let(:query) { :mine }

      it "is the let" do
        expect(query).to eq :mine
      end
    end
  end
end
