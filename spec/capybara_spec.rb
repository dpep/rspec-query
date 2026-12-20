# A stand-in for Capybara::DSL, which capybara/rspec includes into feature
# specs (rspec-rails, into system specs), after RSpec::Matchers.
module Capybara
  module DSL
    def query(*) = raise(NoMethodError, "Capybara's query")
  end
end

# A user's own query helper, e.g. for GraphQL.
module OwnQueryHelper
  def query(doc) = "ran #{doc}"
end

RSpec.configure do |config|
  config.include Capybara::DSL, type: :feature
  config.include Capybara::DSL, type: :system
  config.include Capybara::DSL, capybara_everywhere: true
  config.include OwnQueryHelper, own_query_helper: true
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

  RSpec.describe "query in a #{type} spec that includes a query helper", type: do
    include OwnQueryHelper

    it "is the helper" do
      expect(query("{ me }")).to eq "ran { me }"
    end
  end
end

RSpec.describe "query in a feature spec with a configured query helper", type: :feature, own_query_helper: true do
  it "is the helper" do
    expect(query("{ me }")).to eq "ran { me }"
  end
end

RSpec.describe "query with Capybara::DSL included without a type", capybara_everywhere: true do
  it "is the matcher" do
    expect { User.first }.to query(:users).once
  end
end
