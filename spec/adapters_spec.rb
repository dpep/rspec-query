# Real AR operations on whichever adapter spec/support/database.rb connected
# to: sqlite by default, postgres or mysql when DATABASE_URL is set.
RSpec.describe "SQL analysis on #{ActiveRecord::Base.connection.adapter_name}" do
  around do |example|
    ActiveRecord::Base.transaction do
      example.run
      raise ActiveRecord::Rollback
    end
  end

  let!(:user) { User.create!(name: "a") }
  let!(:post) { Post.create!(user:, title: "x") }
  let!(:order) { Order.create!(user:, total: 3) }

  before { Payment.create!(order:, amount: 3) }

  # [operation, tables] for each query the block made, in order
  def analyzed(&)
    RSpec::Query.capture(&).map { |q| [q.operation, q.tables] }
  end

  {
    "where" => [-> { User.where(name: "a").to_a }, [[:select, %w[users]]]],
    "exists?" => [-> { User.where(name: "a").exists? }, [[:select, %w[users]]]],
    "count" => [-> { User.count }, [[:select, %w[users]]]],
    "count with limit" => [-> { User.limit(5).count }, [[:select, %w[users]]]],
    "pluck" => [-> { User.joins(:orders).pluck(:name, "orders.total") }, [[:select, %w[users orders]]]],
    "joins" => [-> { Post.joins(:user).where(users: { name: "a" }).to_a }, [[:select, %w[posts users]]]],
    "nested joins" => [-> { User.joins(posts: :comments).to_a }, [[:select, %w[users posts comments]]]],
    "left_joins" => [-> { User.left_joins(:orders).where(orders: { id: nil }).to_a }, [[:select, %w[users orders]]]],
    "includes" => [-> { User.includes(:posts).to_a }, [[:select, %w[users]], [:select, %w[posts]]]],
    "preload" => [-> { User.preload(:posts, :orders).to_a }, [[:select, %w[users]], [:select, %w[posts]], [:select, %w[orders]]]],
    "eager_load" => [-> { User.eager_load(:posts).to_a }, [[:select, %w[users posts]]]],
    "subquery" => [-> { Post.where(user_id: User.where(name: "a").select(:id)).to_a }, [[:select, %w[posts users]]]],
    "from subquery" => [-> { User.from(User.where(name: "a"), :users).to_a }, [[:select, %w[users]]]],
    "with" => [-> { Post.with(recent: Post.where(title: "x")).joins("JOIN recent ON recent.id = posts.id").to_a }, [[:select, %w[posts]]]],
    "insert_all" => [-> { Comment.insert_all([{ body: "it's", post_id: 1 }, { body: "C:\\", post_id: 1 }]) }, [[:insert, %w[comments]]]],
    "upsert_all" => [-> { Order.upsert_all([{ id: 1, total: 5, user_id: 1 }]) }, [[:insert, %w[orders]]]],
    "create" => [-> { User.create!(name: "b") }, [[:insert, %w[users]]]],
    "update_all" => [-> { Order.where(user_id: 1).update_all(total: 9) }, [[:update, %w[orders]]]],
    "update_all with joins" => [-> { Order.joins(:user).where(users: { name: "a" }).update_all(total: 8) }, [[:update, %w[orders users]]]],
    "delete_all" => [-> { Payment.where(amount: 0).delete_all }, [[:delete, %w[payments]]]],
    "delete_all with joins" => [-> { Payment.joins(:order).where(orders: { total: 0 }).delete_all }, [[:delete, %w[payments orders]]]],
  }.each do |label, (block, expected)|
    it label do
      expect(analyzed(&block)).to eq expected
    end
  end

  it "update" do
    expect(analyzed { user.update!(name: "z") }).to eq [[:update, %w[users]]]
  end

  it "destroy" do
    expect(analyzed { post.destroy }).to eq [[:delete, %w[posts]]]
  end

  it "write_tables leaves out tables only read" do
    writes = RSpec::Query.capture do
      Post.where(user_id: User.where(name: "a").select(:id)).delete_all
      Order.joins(:user).where(users: { name: "a" }).update_all(total: 8)
      Comment.insert_all([{ body: "c", post_id: 1 }])
    end.map { |q| RSpec::Query::SQL.write_tables(q.sql) }

    expect(writes).to eq [%w[posts], %w[orders], %w[comments]]
  end

  it "has_many through-style join" do
    expect(analyzed { Payment.joins(:order).where(orders: { user_id: user.id }).to_a }).to eq [[:select, %w[payments orders]]]
  end

  it "fingerprints includes loads of different sizes alike" do
    # a single key preloads with "= ?", so compare two keys with three
    2.times { User.create!(name: "b") }
    one, two = [User.limit(2), User.all].map do |users|
      RSpec::Query.capture { users.includes(:posts).to_a }.to_a.last
    end

    expect(one.fingerprint).to eq two.fingerprint
  end

  it "fingerprints insert_all calls of different sizes alike" do
    one, two = [1, 3].map do |n|
      RSpec::Query.capture { Comment.insert_all(Array.new(n) { |i| { body: "c#{i}" } }) }.first
    end

    expect(one.fingerprint).to eq two.fingerprint
  end

  describe "an elided INSERT" do
    let(:model) { Class.new(ActiveRecord::Base) { self.table_name = "gadgets" } }

    before do
      # as Rails' defaults since 7.0: an INSERT names every column
      model.partial_inserts = false
      model.connection.create_table(:gadgets, force: true) { |t| t.string :name }
    end

    after { model.connection.drop_table(:gadgets) }

    def inserts
      model.reset_column_information
      RSpec::Query.capture do
        model.create!(name: "a")
        model.insert_all([{ name: "b" }, { name: "c" }])
      end.map { |query| [query.fingerprint, RSpec::Query::SQL.elide_insert(query.fingerprint)] }.transpose
    end

    it "is the same after the table gains a column" do
      fingerprints, elided = inserts
      model.connection.add_column(:gadgets, :note, :string)
      wider_fingerprints, wider_elided = inserts

      expect(wider_fingerprints).not_to eq fingerprints
      expect(wider_elided).to eq elided
    end

    it "is the same after the table gains a column with a function default" do
      _, elided = inserts
      # recreated, since sqlite can't add one to an existing table
      model.connection.create_table(:gadgets, force: true) do |t|
        t.string :name
        t.string :token, default: -> { "(lower('X'))" }
      end

      expect(inserts.last).to eq elided
    end
  end
end
