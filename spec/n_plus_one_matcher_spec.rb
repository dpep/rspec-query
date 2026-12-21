RSpec.describe RSpec::Query::NPlusOneMatcher do
  let(:posts) { 'SELECT "posts".* FROM "posts" WHERE "posts"."user_id" = ?' }
  let(:loop_site) { ["app/views/users/index.html.erb:5", "app/controllers/users_controller.rb:8"] }
  let(:post_query) { build_query(posts, binds: [1], backtrace: loop_site) }
  let(:users) { build_query('SELECT "users".* FROM "users"') }

  it "passes not_to when nothing repeats" do
    stub_capture(users, post_query)
    expect {}.not_to cause_n_plus_one
  end

  it "reports each group with its count, fingerprint and call site" do
    stub_capture(users, post_query, post_query, post_query)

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
    stub_capture(post_query, post_query)
    expect {}.to cause_n_plus_one
  end

  it "lists the queries when a pinned N+1 goes away" do
    stub_capture(users)
    expect {
      expect {}.to cause_n_plus_one
    }.to fail_with(<<~MSG.chomp)
      expected block to cause N+1 queries, but no query repeated; if the N+1 is fixed, remove this pin or change it to `not_to`
        - SELECT "users".* FROM "users"  (users)
    MSG
  end

  it "says so when identical queries came from different call stacks" do
    stub_capture(post_query, build_query(posts, binds: [2], backtrace: ["app/models/user.rb:3"]), users)
    expect {
      expect {}.to cause_n_plus_one
    }.to fail_with(<<~MSG.chomp)
      expected block to cause N+1 queries, but 2 identical queries came from different call stacks, databases or requests
        - #{posts}  [1]  (posts)
            from app/views/users/index.html.erb:5
        - #{posts}  [2]  (posts)
            from app/models/user.rb:3
        - SELECT "users".* FROM "users"  (users)
    MSG
  end

  it "says so when no queries were made" do
    stub_capture
    expect {
      expect {}.to cause_n_plus_one
    }.to fail_with("expected block to cause N+1 queries, but no queries were made")
  end

  describe "narrowing" do
    let(:comments) { 'SELECT "comments".* FROM "comments" WHERE "comments"."post_id" = ?' }
    let(:comment_query) { build_query(comments, backtrace: ["app/views/posts/show.html.erb:9"]) }

    before do
      stub_capture(post_query, post_query, comment_query, comment_query)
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

    it "leaves out the groups on the given tables, models or patterns" do
      expect {}.not_to cause_n_plus_one.except(Post, /"comments"/)
      expect {}.to cause_n_plus_one.except(:users)
      expect {
        expect {}.not_to cause_n_plus_one.except(:posts, :users)
      }.to fail_with(<<~MSG.chomp)
        expected block not to cause N+1 queries except on "posts" or "users", but found 1:
          2x #{comments}
              from app/views/posts/show.html.erb:9
      MSG
    end

    it "lists the excepted groups when a pinned one goes away" do
      expect {
        expect {}.to cause_n_plus_one.except(:posts, :comments)
      }.to fail_including(
        'expected block to cause N+1 queries except on "posts" or "comments", but found 2 elsewhere:',
        "2x #{posts}", "2x #{comments}",
      )
    end

    it "applies on and except together" do
      expect {}.not_to cause_n_plus_one.on(:posts).except(:posts)
      expect {
        expect {}.not_to cause_n_plus_one.except(:comments).on(:posts, :comments)
      }.to fail_with(<<~MSG.chomp)
        expected block not to cause N+1 queries on "posts" or "comments" except on "comments", but found 1:
          2x #{posts}
              from app/views/users/index.html.erb:5
                   app/controllers/users_controller.rb:8
      MSG
    end

    it "treats a group as on every table it touches, for on and except alike" do
      joined = 'SELECT "posts".* FROM "posts" INNER JOIN "users" ON "users"."id" = "posts"."user_id" WHERE "users"."id" = ?'
      query = build_query(joined, backtrace: ["app/models/post.rb:4"])
      stub_capture(query, query)

      expect {}.to cause_n_plus_one.on(:users)
      expect {}.not_to cause_n_plus_one.except(:users)
    end

    it "refuses a second except, an empty one, or a model with no table" do
      expect { cause_n_plus_one.except(:posts).except(User) }.to raise_error(
        ArgumentError, "except takes every target in one call: `except(:posts, :users)`",
      )
      expect { cause_n_plus_one.except }.to raise_error(ArgumentError, "except needs at least one table, model or pattern")
      expect { cause_n_plus_one.except(ApplicationRecord) }.to raise_error(ArgumentError, /ApplicationRecord has no table/)
    end

    it "refuses a second on or matching" do
      expect { cause_n_plus_one.on(:posts).on(User) }.to raise_error(
        ArgumentError, "on takes every target in one call: `on(:posts, :users)`",
      )
      expect { cause_n_plus_one.matching(/a/).matching("b") }.to raise_error(
        ArgumentError, "matching takes one pattern, and this already matches /a/; to require both, use `matching(/(?=.*a)(?=.*b)/m)`",
      )
    end

    it "refuses targets, pointing at on" do
      expect { cause_n_plus_one(User, /x/) }.to raise_error(
        ArgumentError, "cause_n_plus_one takes no targets; narrow it with on: `cause_n_plus_one.on(:users, /x/)`",
      )
    end

    it "refuses a value, asking for a block" do
      expect { expect(User).not_to cause_n_plus_one }.to raise_error(
        ArgumentError, "cause_n_plus_one needs a block: `expect { ... }.not_to cause_n_plus_one`",
      )
    end

    it "rejects an empty or invalid narrowing" do
      expect { cause_n_plus_one.on }.to raise_error(ArgumentError, /at least one table, model or pattern/)
      expect { cause_n_plus_one.on(1) }.to raise_error(ArgumentError, /got 1/)
      expect { cause_n_plus_one.matching(1) }.to raise_error(ArgumentError, /Regexp or String/)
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
      2.times { |i| User.create!(name: "u#{i}").posts.create!(title: "t") }
    end

    it "catches a lazy association in a loop" do
      expect { User.all.each { |user| user.posts.to_a } }.to cause_n_plus_one
      expect {
        expect { User.all.each { |user| user.posts.to_a } }.not_to cause_n_plus_one
      }.to fail_including("but found 1:", "2x ", 'FROM "posts"', "n_plus_one_matcher_spec.rb")
    end

    it "catches an N+1 inside a batch loop" do
      expect {
        expect { User.find_each { |user| user.posts.to_a } }.not_to cause_n_plus_one
      }.to fail_including("but found 1:", "2x ", 'FROM "posts"')
    end

    it "catches an N+1 that batch iteration calls into for each record" do
      expect { Post.find_each.map(&:user) }.to cause_n_plus_one.on(:users)
      expect { Post.find_each(&:user) }.to cause_n_plus_one.on(:users)
      expect { Post.in_batches.each_record.map(&:user) }.to cause_n_plus_one.on(:users)
    end

    it "catches an N+1 from a callback run by batch iteration" do
      user_class = Class.new(ActiveRecord::Base) do
        self.table_name = "users"
        def self.name = "User"
        has_many :posts, foreign_key: :user_id, dependent: :destroy
      end

      expect { user_class.find_each(&:destroy) }.to cause_n_plus_one.on(:posts)
    end

    it "catches a batch loop run once per record" do
      users = User.order(:id).to_a
      expect { users.each { |user| user.posts.find_each(&:title) } }.to cause_n_plus_one
    end

    it "flags a batch loop over twice its batch size, as each later page repeats one query" do
      expect {
        expect { User.find_each(batch_size: 1, &:name) }.not_to cause_n_plus_one
      }.to fail_including(<<~MSG.chomp)
        expected block not to cause N+1 queries, but found 1:
          2x SELECT "users".* FROM "users" WHERE "users"."id" > ? ORDER BY "users"."id" ASC LIMIT ?
              from spec/n_plus_one_matcher_spec.rb:#{__LINE__ - 4}
      MSG
    end

    it "narrows a batch loop's page query away with on" do
      expect { User.find_each(batch_size: 1, &:name) }.not_to cause_n_plus_one.on(:posts)
    end

    it "allow-lists a known N+1 and still catches the rest" do
      Post.find_each { |post| post.comments.create!(body: "c") }
      expect { Post.all.each { |post| post.user.name; post.comments.to_a } }.not_to cause_n_plus_one.except(:comments, :users)
      expect {
        expect { Post.all.each { |post| post.user.name; post.comments.to_a } }.not_to cause_n_plus_one.except(:comments)
      }.to fail_including(<<~MSG.chomp)
        expected block not to cause N+1 queries except on "comments", but found 1:
          2x SELECT "users".* FROM "users" WHERE "users"."id" = ? LIMIT ?
              from spec/n_plus_one_matcher_spec.rb:#{__LINE__ - 4}
      MSG
    end

    it "passes once the association is preloaded" do
      expect { User.includes(:posts).each { |user| user.posts.to_a } }.not_to cause_n_plus_one
    end
  end
end
