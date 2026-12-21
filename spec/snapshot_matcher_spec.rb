RSpec.describe RSpec::Query::SnapshotMatcher do
  let(:users) { 'SELECT "users".* FROM "users" WHERE "users"."id" = ? LIMIT ?' }
  let(:orders) { 'SELECT "orders".* FROM "orders" WHERE "orders"."user_id" = ?' }
  let(:insert_order) { 'INSERT INTO "orders" ("user_id") VALUES (?)' }
  let(:dir) { Pathname(Dir.mktmpdir) }
  let(:file) { dir.join("snapshot_matcher", "checkout.txt") }

  around do |example|
    saved = ENV.to_h.slice("CI", "UPDATE_QUERY_SNAPSHOTS")
    ENV.delete("CI")
    ENV.delete("UPDATE_QUERY_SNAPSHOTS")
    example.run
  ensure
    ENV.delete("CI")
    ENV.delete("UPDATE_QUERY_SNAPSHOTS")
    ENV.update(saved)
  end

  let(:messages) { [] }

  before do
    allow(described_class).to receive(:dir).and_return(dir)
    allow(RSpec.configuration.reporter).to receive(:message) { |message| messages << message }
  end

  after { FileUtils.rm_rf(dir) }

  def record(*lines)
    file.dirname.mkpath
    file.write(lines.map { |line| "#{line}\n" }.join)
  end

  describe "a missing snapshot" do
    it "is written, one fingerprint per line, and passes" do
      stub_capture(users, "SELECT \"orders\".* FROM \"orders\" WHERE \"orders\".\"id\" IN (1, 2, 3)")
      expect {}.to match_query_snapshot("checkout")

      expect(file.read).to eq <<~TXT
        #{users}
        SELECT "orders".* FROM "orders" WHERE "orders"."id" IN (?)
      TXT
      expect(messages).to eq ["Wrote query snapshot #{file}"]
    end

    it "leaves out an INSERT's columns" do
      ENV["CI"] = "true"
      record("INSERT INTO \"orders\" (...) VALUES (?)", users)
      stub_capture(insert_order, users)
      expect {}.to match_query_snapshot("checkout")
    end

    it "is named after the spec file and the example" do
      stub_capture(users)
      expect {}.to match_query_snapshot

      expect(dir.join("snapshot_matcher", "rspec_query_snapshotmatcher_a_missing_snapshot_is_named_after_the_spec_file_and_the_example.txt")).to exist
    end

    it "fails in CI, and isn't written" do
      ENV["CI"] = "true"
      stub_capture(users)

      expect {
        expect {}.to match_query_snapshot("checkout")
      }.to fail_with(<<~MSG.chomp)
        expected block to match the query snapshot #{file}, but it doesn't exist
          - #{users}  (users)
        To record it, run the spec with UPDATE_QUERY_SNAPSHOTS=1, or outside CI, and commit the file.
      MSG
      expect(file).not_to exist
    end
  end

  describe "a recorded snapshot" do
    it "passes on the same queries, whatever their values" do
      ENV["UPDATE_QUERY_SNAPSHOTS"] = "1"
      record(users)
      stub_capture('SELECT "users".* FROM "users" WHERE "users"."id" = 7 LIMIT 1')

      expect {}.to match_query_snapshot("checkout")
      expect(messages).to be_empty
    end

    it "fails on a changed query, with a diff and the new query's call site, and isn't rewritten" do
      record(users, orders)
      stub_capture(users, build_query(insert_order, binds: [1], backtrace: ["app/checkout.rb:4"]), orders)

      expect {
        expect {}.to match_query_snapshot("checkout")
      }.to fail_with(<<~MSG.chomp)
        expected block to match the query snapshot #{file}
         #{users}
        +INSERT INTO "orders" (...) VALUES (?)
         #{orders}
        Queries added:
          * #{insert_order}  [1]  (orders)
              from app/checkout.rb:4
        To accept the change, rerun the spec with UPDATE_QUERY_SNAPSHOTS=1 and commit the file.
      MSG
      expect(file.read).to eq "#{users}\n#{orders}\n"
    end

    it "fails when the order changes" do
      record(users, orders)
      stub_capture(orders, users)

      expect {
        expect {}.to match_query_snapshot("checkout")
      }.to raise_error(RSpec::Expectations::ExpectationNotMetError) { |error|
        expect(error.message.lines(chomp: true)).to include("-#{users}", " #{orders}", "+#{users}")
      }
    end

    it "fails when every query is gone" do
      record(users)
      stub_capture

      expect {
        expect {}.to match_query_snapshot("checkout")
      }.to fail_with(<<~MSG.chomp)
        expected block to match the query snapshot #{file}
        -#{users}
        To accept the change, rerun the spec with UPDATE_QUERY_SNAPSHOTS=1 and commit the file.
      MSG
    end

    it "is rewritten with UPDATE_QUERY_SNAPSHOTS, and passes" do
      ENV["UPDATE_QUERY_SNAPSHOTS"] = "1"
      ENV["CI"] = "true"
      record(users)
      stub_capture(orders)

      expect {}.to match_query_snapshot("checkout")
      expect(file.read).to eq "#{orders}\n"
      expect(messages).to eq ["Updated query snapshot #{file}"]
    end

    it "isn't rewritten when UPDATE_QUERY_SNAPSHOTS is 0" do
      ENV["UPDATE_QUERY_SNAPSHOTS"] = "0"
      record(users)
      stub_capture(orders)

      expect {
        expect {}.to match_query_snapshot("checkout")
      }.to fail_with(/^\+#{Regexp.escape(orders)}$/)
    end
  end

  it "records real queries with their database, in an app with several" do
    expect {
      User.where(name: "ada").to_a
      AnimalAudit.where(note: "x").to_a
    }.to match_query_snapshot("checkout")

    lines = file.read.lines(chomp: true)
    expect(lines).to match [/users.*= \? @primary$/, /audits.*= \? @animals$/]
  end

  describe "naming" do
    it "needs a distinct name for each snapshot in an example" do
      stub_capture(users)
      expect {}.to match_query_snapshot("checkout")
      expect {}.to match_query_snapshot("refund")

      expect {
        expect {}.to match_query_snapshot("checkout")
      }.to raise_error(ArgumentError, %(this example already has a query snapshot named "checkout"; give each one its own name, as in `match_query_snapshot("checkout_2")`))
    end

    it "refuses a snapshot another example already wrote this run" do
      stub_capture(users)
      expect {}.to match_query_snapshot("checkout")

      first = RSpec.current_example
      other = instance_double(RSpec::Core::Example, id: "./spec/other_spec.rb[1:1]", file_path: first.file_path, full_description: "other")
      allow(RSpec).to receive(:current_example).and_return(other)

      expect {
        expect {}.to match_query_snapshot("checkout")
      }.to raise_error(ArgumentError, "#{file} is already the query snapshot of #{first.id}; give one of them its own name, as in `match_query_snapshot(\"checkout_2\")`")
    end

    # an example whose description is the text
    def described(text)
      example = instance_double(RSpec::Core::Example, id: "x[1:1]", file_path: RSpec.current_example.file_path, full_description: text)
      allow(RSpec).to receive(:current_example).and_return(example)
    end

    def snapshots = dir.glob("**/*.txt").map { |path| path.basename.to_s }

    it "keeps letters and digits of any script" do
      stub_capture(users)
      described("Checkout カードを請求する: Ünïcode №1")
      expect {}.to match_query_snapshot

      expect(snapshots).to eq ["checkout_カードを請求する_ünïcode_1.txt"]
    end

    it "finds one file for a name however its accents are composed" do
      name = "Café İzmir"
      slugs = %i[nfc nfd].map { |form| described_class.slug(name.unicode_normalize(form)) }

      expect(slugs.uniq.size).to eq 1
      expect(slugs.first).to be_unicode_normalized(:nfc)
    end

    it "refuses a name or description with no letters or digits" do
      message = "%s has no letters or digits to name a query snapshot with; name it, as in `match_query_snapshot(\"short_name\")`"
      expect {
        expect {}.to match_query_snapshot("!!")
      }.to raise_error(ArgumentError, format(message, '"!!"'))

      described("→ !")
      expect {
        expect {}.to match_query_snapshot
      }.to raise_error(ArgumentError, format(message, '"→ !"'))
    end

    it "refuses a file name over 255 bytes, before running the block" do
      stub_capture(users)
      described("あ" * 83 + "ab") # 251 bytes, 255 with .txt
      expect {}.to match_query_snapshot

      described("あ" * 84)
      expect {
        expect { raise "ran" }.to match_query_snapshot
      }.to raise_error(ArgumentError, "the example's description makes a 256-byte query snapshot file name, over the 255 a file system allows; " \
                                      "name it, as in `match_query_snapshot(\"short_name\")`")
    end
  end

  it "refuses not_to" do
    expect {
      expect {}.not_to match_query_snapshot
    }.to raise_error(ArgumentError, "match_query_snapshot can't be used with not_to; a snapshot already fails on any change. To forbid a query, use `not_to query(...)`")
  end

  it "refuses a value instead of a block" do
    expect {
      expect(1).to match_query_snapshot
    }.to raise_error(ArgumentError, "match_query_snapshot needs a block: `expect { ... }.to match_query_snapshot`")
  end
end
