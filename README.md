rspec-query
======
![Gem](https://img.shields.io/gem/dt/rspec-query?style=plastic)
[![codecov](https://codecov.io/gh/dpep/rspec-query/branch/main/graph/badge.svg)](https://codecov.io/gh/dpep/rspec-query)


RSpec matchers for ActiveRecord queries: which tables a block touches, how often, whether it has an N+1, and whether its queries changed.

```ruby
expect { User.first }.to query(User).once
expect { checkout }.to only_query(:users, :orders, :payments)
expect { checkout }.to write_to_database(orders: 2, payments: 1)
expect { get "/users" }.not_to cause_n_plus_one
```

Each matcher records its block's queries, reads the tables from the SQL, and on
failure lists every query with its binds, tables and call site. There's nothing
to set up, and it works in model, request, feature and system specs. Coming from
another gem? Here's [how it compares](docs/comparison.md).


## Installation

```ruby
# Gemfile
group :test do
  gem "rspec-query"
end
```

In Rails, Bundler loads it; there's nothing to require. Elsewhere, add
`require "rspec/query"` to `spec_helper.rb`.

Put the code under test in `expect { }` and the setup outside it. A request
spec and a model spec:

```ruby
RSpec.describe "GET /users", type: :request do
  # two or more users, so an N+1 has something to repeat
  before { 2.times { User.create!(name: "ada").posts.create!(title: "hello") } }

  it "loads users and their posts in two queries" do
    expect { get "/users" }.not_to cause_n_plus_one
    expect { get "/users" }.to query.exactly(2).times
  end
end

RSpec.describe User do
  let!(:user) { User.create!(name: "ada") }

  it "loads posts in one query" do
    expect { user.posts.to_a }.to query(:posts).once
  end
end
```


## Good to know

- **Everything inside `expect { }` counts**, including a lazy `let` loading for
  the first time and your own lookups (`Post.first.id`). Setup inside the
  block is the usual cause of a count higher than you expect, and it can make
  `to query(:users)` pass for the wrong reason. Load setup before the block, or
  use `let!`.
- **So does whatever the block sets off**: callbacks, `after_commit`, jobs that
  perform inside it, and queries from other threads, such as a Capybara
  server's. [What counts](docs/query.md#what-counts) has the details.
- **Transactions, schema lookups and query-cache hits don't count**, so they
  can't break an `at_most`. [Ignored queries](#ignored-queries) has the list.
- **An N+1 needs at least two rows.** With one, nothing repeats, so
  `not_to cause_n_plus_one` passes whatever the code does. Seed two or more.
- **Your own `query` hides the matcher.** A `let(:query)` or `def query` wins,
  and the call fails with a confusing error. Use
  [`make_queries`](docs/query.md#make_queries) in that group.

The first one, in practice:

```ruby
RSpec.describe "loading a user's posts" do
  let(:author) { User.first }

  it "passes, but only because the let loads users inside the block" do
    expect { author.posts.to_a }.to query(:users)
  end

  it "loads the let first, so the block's own queries are all that count" do
    author
    expect { author.posts.to_a }.not_to query(:users)
  end
end
```


## query

```ruby
expect { User.first }.to query      # at least one query
expect { user.name }.not_to query   # no queries at all
```

Give it targets to say what was queried. A target is a table name, a model, or
a `Regexp` matched against the SQL:

```ruby
expect { checkout }.to query(:users)      # Symbol or String
expect { checkout }.to query(Order)       # the model's table_name
expect { dashboard }.to query(/COUNT\(/)  # any query whose SQL matches
```

Count with a chain, which counts every query when it has no target, or put
per-target counts in a hash. A count is an Integer or a Range:

```ruby
expect { checkout }.to query.exactly(4).times  # every query, like assert_queries_count
expect { checkout }.to query(Order).twice
expect { dashboard }.to query.between(1..3).times
expect { checkout }.to query(users: 1, Order => 2)
expect { dashboard }.to query(orders: 1..3, /COUNT\(/ => 1)
```

The [query guide](docs/query.md) covers count chains, narrowing with
`.matching`, and `make_queries` for groups that define their own `query`.


## only_query

`query` means "at least these": the block can touch other tables too.
`only_query` means "only these": it also fails if any query touches a table you
didn't list.

```ruby
expect { checkout }.to query(:users)  # passes, though checkout writes orders and payments
expect { checkout }.to only_query(:users, :orders, :payments)
expect { checkout }.to only_query(users: 1, orders: 2, payments: 1)
```

To allow a table without requiring it, or to see how a join counts, read
[more on only_query](docs/query.md#only_query).


## write_to_database

Like `query`, counting only inserts, updates and deletes. Reads in the block are
ignored.

```ruby
expect { user.orders.to_a }.not_to write_to_database
expect { checkout }.to write_to_database(orders: 2, payments: 1)
expect { checkout }.not_to write_to_database(:users)
```

[What counts as a write](docs/query.md#write_to_database) covers subqueries,
TRUNCATE and writable CTEs.


## cause_n_plus_one

```ruby
expect { User.all.each { |user| user.posts.to_a } }.to cause_n_plus_one
expect { User.includes(:posts).each { |user| user.posts.to_a } }.not_to cause_n_plus_one
```

An N+1 is the same read, repeated from the same call stack. The
[N+1 guide](docs/n-plus-one.md) has the exact rule, the edge cases, and
narrowing with `.on` and `.except`.


## match_query_snapshot

Records the block's queries, values stripped, to a file under
`spec/query_snapshots/` that you commit. Later runs fail with a diff when a query
is added, removed or changed; rerun with `UPDATE_QUERY_SNAPSHOTS=1` to accept
the change, and it shows up in code review.

```ruby
expect { checkout }.to match_query_snapshot
```

Matchers state the rules you care about; a snapshot is the safety net under
them. The [snapshot guide](docs/snapshots.md) covers the file, naming, CI and
what's recorded.


## capture_queries

For assertions the matchers don't cover, `capture_queries` runs a block and
returns its queries:

```ruby
queries = capture_queries { checkout }

expect(queries.tables).to contain_exactly("users", "orders", "payments")
expect(queries.writes.touching(Order).size).to eq 2
```

The [capture_queries reference](docs/capture-queries.md) lists what the
collection and each query offer.


## Combining matchers

`.and` and `.or` work, and the block runs once:

```ruby
expect { checkout }.to query(:users).and write_to_database(:payments)
```

With `change`, put the query matcher first. RSpec runs the first matcher
closest to the block, so in the other order the queries `change` makes to read
its value count too:

```ruby
expect { checkout }.to query(:orders).twice.and change(Order, :count).by(1)
```

RSpec doesn't support `not_to` with `.and`. Define a negated matcher and use it
with `to`:

```ruby
RSpec::Matchers.define_negated_matcher :not_query, :query

RSpec.describe "checkout" do
  let!(:user) { User.create!(name: "ada") }

  it "reads the user and leaves posts alone" do
    expect { checkout }.to query(:users).and not_query(:posts)
  end
end
```


## Failure messages

Every failure lists all the queries the block made, marking the ones behind the
failure with `*`. With several targets or `only_query`, a per-target summary
comes first. A changed snapshot shows [a diff](docs/snapshots.md#when-it-fails)
instead.

```ruby
expect { checkout }.to only_query(users: 1, orders: 1)
```

```
expected block to only query "users" exactly 1 time and "orders" exactly 1 time
  users: 1 (ok)
  orders: 2 (expected exactly 1 time)
  payments: 1 (not listed)
  - SELECT "users".* FROM "users" WHERE "users"."id" = ? LIMIT ?  [1, 1]  (users)
      from app/services/checkout.rb:3
  * INSERT INTO "orders" ("user_id", "total") VALUES (?, ?) RETURNING "id"  [1, 10]  (orders)
      from app/services/checkout.rb:4
  * INSERT INTO "payments" ("order_id", "amount") VALUES (?, ?) RETURNING "id"  [1, 10]  (payments)
      from app/services/checkout.rb:5
  * UPDATE "orders" SET "status" = ? WHERE "orders"."id" = ?  ["paid", 1]  (orders)
      from app/services/checkout.rb:6
```

Each entry shows the SQL, its binds, the tables it touched, and the nearest
line of your code that ran it, relative to the project root. In an app with
more than one database, the tables end with the query's database, as in
`(audits @animals)`. A query from a thread other than the example's ends with
`(other thread)`.


## Ignored queries

Some queries aren't really the block's, so they don't count:

| entry | ignores |
|---|---|
| `:schema` | ActiveRecord's schema lookups |
| `:transaction` | BEGIN, COMMIT, ROLLBACK and savepoints |
| `:cached` | query-cache hits, which never reach the database |

`RSpec::Query.ignore` is that list. Add a `Regexp` to ignore app noise, or
remove an entry to count it. Unlike patterns elsewhere, these Regexps see SQL
comments, so they can match a query-log tag.

```ruby
# spec/spec_helper.rb
RSpec::Query.ignore << /pg_try_advisory_lock/
RSpec::Query.ignore.delete(:cached)
```

A change lasts as long as the scope that made it:

- in an example or `before(:each)`: that example
- in `before(:context)`: that group and its nested groups
- in `spec_helper.rb`, `before(:suite)`, or a `describe` body outside any hook:
  the whole suite


## Documentation

- [query, only_query and write_to_database](docs/query.md): targets, counts and what counts, `.matching`, `make_queries`
- [cause_n_plus_one](docs/n-plus-one.md): what counts as an N+1, narrowing, and threads, requests and jobs
- [match_query_snapshot](docs/snapshots.md): the snapshot file, updating it, naming, and CI
- [capture_queries](docs/capture-queries.md): the query collection, for custom assertions
- [Compared with other libraries](docs/comparison.md), and migrating from them
- [CHANGELOG](CHANGELOG.md)


----
## Contributing

Yes please  :)

1. Fork it
1. Create your feature branch (`git checkout -b my-feature`)
1. Ensure the tests pass (`bundle exec rspec`)
1. Commit your changes (`git commit -am 'awesome new feature'`)
1. Push your branch (`git push origin my-feature`)
1. Create a Pull Request

[DESIGN.md](DESIGN.md) explains how the gem is built and why, including the SQL tokenizer.
