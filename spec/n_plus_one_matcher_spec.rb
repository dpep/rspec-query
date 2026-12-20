RSpec.describe RSpec::Query::NPlusOneMatcher do
  let(:posts) { 'SELECT "posts".* FROM "posts" WHERE "posts"."user_id" = ?' }
  let(:loop_site) { ["app/views/users/index.html.erb:5", "app/controllers/users_controller.rb:8"] }
  let(:post_query) { build_query(posts, binds: [1], backtrace: loop_site) }
  let(:users) { build_query('SELECT "users".* FROM "users"') }

  # n_plus_ones is lane B's; these specs pin the matcher, not the grouping rule.
  def stub_groups(queries, groups)
    allow(queries).to receive(:n_plus_ones).and_return(groups.map { |group| RSpec::Query::Queries.new(group) })
  end

  it "passes not_to when nothing repeats" do
    stub_groups(stub_capture(users, post_query), [])
    expect {}.not_to cause_n_plus_one
  end

  it "reports each group with its count, fingerprint and call site" do
    queries = stub_capture(users, post_query, post_query, post_query)
    stub_groups(queries, [[post_query] * 3])

    expect {
      expect {}.not_to cause_n_plus_one
    }.to fail_with(<<~MSG.chomp)
      expected block not to cause N+1 queries, but found 1:
        3x #{posts}
            from app/views/users/index.html.erb:5
                 app/controllers/users_controller.rb:8
    MSG
  end

  it "can pin a known N+1" do
    stub_groups(stub_capture(post_query, post_query), [[post_query] * 2])
    expect {}.to cause_n_plus_one
  end

  it "lists the queries when a pinned N+1 goes away" do
    stub_groups(stub_capture(users), [])
    expect {
      expect {}.to cause_n_plus_one
    }.to fail_with(<<~MSG.chomp)
      expected block to cause N+1 queries, but no query repeated
        - SELECT "users".* FROM "users"  (users)
    MSG
  end

  it "says so when no queries were made" do
    stub_groups(stub_capture, [])
    expect {
      expect {}.to cause_n_plus_one
    }.to fail_with("expected block to cause N+1 queries, but no queries were made")
  end

  describe "narrowing" do
    let(:comments) { 'SELECT "comments".* FROM "comments" WHERE "comments"."post_id" = ?' }
    let(:comment_query) { build_query(comments, backtrace: ["app/views/posts/show.html.erb:9"]) }

    before do
      queries = stub_capture(post_query, post_query, comment_query, comment_query)
      stub_groups(queries, [[post_query] * 2, [comment_query] * 2])
    end

    it "keeps only the groups on the given tables or models" do
      expect {}.to cause_n_plus_one.on(Post)
      expect {}.not_to cause_n_plus_one.on(:users)
      expect {
        expect {}.not_to cause_n_plus_one.on(:comments, :users)
      }.to fail_with(<<~MSG.chomp)
        expected block not to cause N+1 queries on "comments" or "users", but found 1:
          2x #{comments}
              from app/views/posts/show.html.erb:9
      MSG
    end

    it "takes patterns alongside tables" do
      expect {}.to cause_n_plus_one.on(:users, /"comments"/)
      expect {
        expect {}.not_to cause_n_plus_one.on(/"post_id"/)
      }.to fail_including('expected block not to cause N+1 queries on /"post_id"/, but found 1:')
    end

    it "keeps only the groups whose SQL matches" do
      expect {}.not_to cause_n_plus_one.matching(/FOR UPDATE/)
      expect {}.to cause_n_plus_one.on(:posts).matching('"user_id"')
    end

    it "shows the groups it left out when a pinned one goes away" do
      expect {
        expect {}.to cause_n_plus_one.on(:users)
      }.to fail_including('expected block to cause N+1 queries on "users", but found 2 elsewhere:', "2x #{comments}")
    end

    it "rejects an empty or invalid narrowing" do
      expect { cause_n_plus_one.on }.to raise_error(ArgumentError, /at least one table, model or pattern/)
      expect { cause_n_plus_one.on(1) }.to raise_error(ArgumentError, /got 1/)
      expect { cause_n_plus_one.matching(1) }.to raise_error(ArgumentError, /Regexp or a String/)
    end
  end

  describe "against a real database", :integration do
    around do |example|
      ActiveRecord::Base.transaction do
        example.run
        raise ActiveRecord::Rollback
      end
    end

    before do
      skip_unless_capture
      RSpec::Query::Queries.new.n_plus_ones
    rescue NotImplementedError
      skip "needs n_plus_ones (lane B)"
    end

    before do
      2.times { |i| User.create!(name: "u#{i}").posts.create!(title: "t") }
    end

    it "catches a lazy association in a loop" do
      expect { User.all.each { |user| user.posts.to_a } }.to cause_n_plus_one
      expect {
        expect { User.all.each { |user| user.posts.to_a } }.not_to cause_n_plus_one
      }.to fail_including("but found 1:", "2x ", 'FROM "posts"', "n_plus_one_matcher_spec.rb")
    end

    it "passes once the association is preloaded" do
      expect { User.includes(:posts).each { |user| user.posts.to_a } }.not_to cause_n_plus_one
    end
  end
end
