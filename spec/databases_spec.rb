# Audit and AnimalAudit both use an audits table, in the primary and animals databases.
RSpec.describe "multiple databases" do
  it "records the database each query ran on" do
    queries = capture_queries { Audit.count; AnimalAudit.count }

    expect(queries.map(&:database)).to eq %w[primary animals]
  end

  describe "a model target" do
    it "matches only its own database" do
      expect { AnimalAudit.first }.not_to query(Audit)
      expect { AnimalAudit.first; Audit.first }.to query(Audit).once
      expect { AnimalAudit.create!(note: "n") }.not_to write_to_database(Audit)
      expect(capture_queries { AnimalAudit.first; Audit.first }.touching(AnimalAudit).map(&:database)).to eq ["animals"]
    end

    it "matches any role of its database" do
      expect { AnimalsRecord.connected_to(role: :reading) { AnimalAudit.first } }.to query(AnimalAudit).once
    end

    it "leaves another database's same-named table unlisted for only_query" do
      expect {
        expect { AnimalAudit.first; Audit.first }.to only_query(Audit => 1)
      }.to fail_including("audits: 1 (ok)", "audits @animals: 1 (not listed)")
    end
  end

  it "lets a table name match any database" do
    expect { AnimalAudit.first; Audit.first }.to query(:audits).twice
    expect { AnimalAudit.first; Audit.first }.to only_query(:audits)
  end

  it "doesn't count the same read on two databases as an N+1" do
    expect { [Audit, AnimalAudit].each(&:first) }.not_to cause_n_plus_one
    expect { 2.times { AnimalAudit.first } }.to cause_n_plus_one
  end

  describe "the listing" do
    it "names each query's database in an app with more than one" do
      expect {
        expect { Audit.first; AnimalAudit.first }.to query(Audit).twice
      }.to fail_including("(audits @primary)", "(audits @animals)")

      # the block used one database, and not the one the model is on
      expect {
        expect { AnimalAudit.first }.to query(Audit)
      }.to fail_including("(audits @animals)")
    end

    it "leaves it out in an app with one database" do
      handler = ActiveRecord::Base.connection_handler
      allow(handler).to receive(:connection_pool_list).and_wrap_original do |original, *args|
        original.call(*args).select { |pool| pool.db_config.name == "primary" }
      end

      expect {
        expect { Audit.first }.to query(Audit).twice
      }.to fail_including("(audits)\n")
    end
  end
end
