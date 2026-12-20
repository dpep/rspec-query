rspec-query
======
![Gem](https://img.shields.io/gem/dt/rspec-query?style=plastic)
[![codecov](https://codecov.io/gh/dpep/rspec-query/branch/main/graph/badge.svg)](https://codecov.io/gh/dpep/rspec-query)


RSpec matchers for ActiveRecord queries: which tables a block touches, how often, and whether it has an N+1.

```ruby
expect { User.first }.to query(User).once
expect { checkout }.to only_query(:users, :orders, :payments)
expect { checkout }.to write_to_database(orders: 2, payments: 1)
expect { get "/users" }.not_to cause_n_plus_one
```

Each matcher records the queries its block makes, reads the tables out of the
SQL, and on failure lists every query with its binds, tables and call site.
There's nothing to set up or tear down, and it works in model, request, feature
and system specs.


## Good to know

- **Everything inside `expect { }` counts**, including a lazy `let` loading for
  the first time and your own lookups (`Post.first.id`). That can make
  `to query(:users)` pass for the wrong reason. Load setup before the block, or
  use `let!`.
- **Your own `query` hides the matcher.** A `let(:query)` or `def query` wins,
  and you'll see `wrong number of arguments (given 1, expected 0)`. Use
  [`make_queries`](#make_queries) in that group.
- **Transactions and cache hits don't count.** BEGIN, COMMIT, savepoints and
  query-cache hits never reach a count or an `at_most`. See
  [Ignored queries](#ignored-queries).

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

With several targets, `to` needs each of them and `not_to` needs none of them,
the same as RSpec's `include`:

```ruby
expect { checkout }.to query(:users, Order)
expect { checkout }.not_to query(:posts, :comments)
```

A query touches every table it names, so `Order.joins(:user)` counts for both
`orders` and `users`. Tables are read from the SQL with a tokenizer, not a full
parser. It reads what ActiveRecord generates on sqlite, postgres and mysql
(joins, subqueries, CTEs, schema-qualified names), and hand-written SQL is best
effort. The failure listing shows each query's tables, so a misread is easy to
spot.

Table names match when they're equal, or when one is schema-qualified and its
last part is the other: `query(:users)` matches `public.users`. Two different
schemas never match.

A model target must have its own table. An abstract class, or an STI subclass
sharing its parent's table, raises: their queries can't be told apart, so
target the table or the STI base class.


## Counts

```ruby
expect { User.first }.to query.once
expect { checkout }.to query(Order).twice
expect { checkout }.to query(:payments).exactly(1).times
expect { checkout }.to query.at_most(4).times
expect { dashboard }.to query(:orders).at_least(1).times
```

A count chain takes one target, or none to count every query. Use one count
chain per matcher. For several targets, or for a range, put the counts in a
hash. A count is an Integer or a Range:

```ruby
expect { checkout }.to query(users: 1, Order => 2)
expect { dashboard }.to query(orders: 1..3, /COUNT\(/ => 1)
expect { checkout }.to query(:users, payments: 1)  # a bare target means "at least once"
```

`not_to` doesn't take a count or a hash, and raises if given one: it's unclear
whether `not_to query(:users).once` means "never" or "any number but one". Say
the count you expect instead, with `to`.


## only_query

`query` means "at least these": the block can touch other tables too.
`only_query` means "only these": it also fails if any query touches a table you
didn't list.

```ruby
expect { checkout }.to query(:users)  # passes, though checkout writes orders and payments
expect { checkout }.to only_query(:users, :orders, :payments)
expect { checkout }.to only_query(users: 1, orders: 2, payments: 1)
```

It takes the same targets and counts as `query`. To allow a table without
requiring it, give it `0..`. A `Regexp` target allows the queries it matches,
whatever they touch.

```ruby
expect { checkout }.to only_query(:users, :orders, payments: 0..)
```

Counts are per table, not per statement. One `eager_load` query joins two
tables, so it counts once for each:

```ruby
expect { Post.eager_load(:user).to_a }.to only_query(posts: 1, users: 1)
expect { Post.eager_load(:user).to_a }.to query.once
```

A SELECT with no tables (`SELECT 1`) is always allowed. Any other statement
that names no table, such as `PRAGMA` or `SET`, counts as unlisted.

`not_to only_query` raises, since it can't tell "skipped a listed table" from
"touched another one". Say which you mean with `not_to query(:other_table)`.


## write_to_database

Like `query`, counting only inserts, updates and deletes. Reads in the block are
ignored.

```ruby
expect { user.orders.to_a }.not_to write_to_database
expect { checkout }.to write_to_database(orders: 2, payments: 1)
expect { checkout }.not_to write_to_database(:users)
```

A target counts only the statements that write to that table. A table that's
only read in a subquery or join doesn't count:

```ruby
expect { Post.where(user_id: User.select(:id)).delete_all }.not_to write_to_database(:users)
```

TRUNCATE counts as a delete from each table it names, and a writable CTE
(`WITH d AS (DELETE ...)`) counts as a write.

There's no `only_` form. To check a block writes only to certain tables,
whatever it reads, use [`capture_queries`](#capture_queries):

```ruby
expect(capture_queries { checkout }.writes.tables).to contain_exactly("orders", "payments")
```


## Narrowing with matching

`.matching` keeps only the queries whose SQL matches, then applies the targets
and counts to what's left. That covers the compound case, "queries `orders`
*with* this SQL":

```ruby
expect { dashboard }.to query(:orders).matching(/status/).once
expect { checkout }.to write_to_database(:orders).matching(/UPDATE/).once
expect { checkout }.not_to query.matching("DELETE")
```

A String means different things in different places. As a target it's a table
name; in `.matching` it matches as a substring of the SQL.

A `Regexp` target is different from `.matching`: it's one more thing that must
be queried, and a different query than the tables' can satisfy it.

```ruby
# some query touches orders, and some query counts something
expect { dashboard }.to query(:orders, /COUNT\(/)

# but no single query does both
expect { dashboard }.not_to query(:orders).matching(/COUNT\(/)
```

Patterns, in targets and in `.matching`, skip SQL comments, so query-log tags
(`/*controller:posts*/`) can't satisfy them. `.matching` takes one pattern.
`only_query` doesn't take `.matching`; list a `Regexp` target to allow those
queries instead.


## Combining matchers

`.and` and `.or` work, and the block runs once:

```ruby
expect { checkout }.to query(:users).and write_to_database(:payments)
```


## Failure messages

Every failure lists all the queries the block made, marking the ones behind the
failure with `*`. With several targets or `only_query`, a per-target summary
comes first.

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
line of your code that ran it.


## cause_n_plus_one

```ruby
expect { User.all.each { |user| user.posts.to_a } }.not_to cause_n_plus_one
```

```
expected block not to cause N+1 queries, but found 1:
  2x SELECT "posts".* FROM "posts" WHERE "posts"."user_id" = ?
      from spec/users_spec.rb:172
```

`found 1` is the number of N+1s; `2x` is how often that one query ran.

An N+1 is the same read, repeated from the same call stack: two or more SELECTs
whose SQL is identical once values are replaced with `?`, issued from identical
lines of your code. That's what a loop over an unloaded association does, and
what a method that recurses and queries at each level does. The same lookup on
two different lines isn't one, and neither are writes, which are often repeated
on purpose. Preload, and it passes:

```ruby
expect { User.includes(:posts).each { |user| user.posts.to_a } }.not_to cause_n_plus_one
```

After `includes`, use `size`, not `count`. `count` always runs a `COUNT` query,
so it's an N+1 even with the association loaded:

```ruby
expect { Post.includes(:comments).each { |post| post.comments.count } }.to cause_n_plus_one
expect { Post.includes(:comments).each { |post| post.comments.size } }.not_to cause_n_plus_one
```

`find_each` and `in_batches` load a page at a time. A batch's first page counts
like any other read, so a `find_each` run once per record is an N+1. Only the later
pages, which pick up where the last one stopped, are exempt:

```ruby
expect { User.all.each { |user| user.posts.find_each(&:title) } }.to cause_n_plus_one
expect { User.find_each(batch_size: 1, &:name) }.not_to cause_n_plus_one
```

A query inside the `find_each` or `in_batches` block is still an N+1. To set
those aside, narrow with `.on`.

`.on` narrows to N+1s that touch the given tables or models or match the given
patterns. List every target in one call. `.matching` narrows by SQL:

```ruby
expect { get "/users" }.not_to cause_n_plus_one.on(:posts, :comments)
expect { get "/users" }.not_to cause_n_plus_one.on(Post).matching(/user_id/)
```

`to cause_n_plus_one` pins a known N+1, so you hear about it when someone fixes
it:

```ruby
expect { User.all.each { |user| user.posts.to_a } }.to cause_n_plus_one.on(Post)
```


## capture_queries

For assertions the matchers don't cover, `capture_queries` runs a block and
returns its queries:

```ruby
queries = capture_queries { checkout }

expect(queries.tables).to contain_exactly("users", "orders", "payments")
expect(queries.writes.touching(Order).size).to eq 2
expect(queries.map(&:sql)).to include(a_string_starting_with("UPDATE"))
expect(queries).to include(an_object_having_attributes(operation: :insert, tables: ["payments"]))
```

The collection is `Enumerable`, and its narrowing methods return another
collection, so they chain.

| method | returns |
|---|---|
| `tables` | every table touched, as Strings; after `writes`, the tables written |
| `reads`, `writes` | SELECTs; INSERTs, UPDATEs and DELETEs |
| `touching(target)` | queries on a table or model; after `writes`, writes to it |
| `matching(pattern)` | queries whose SQL matches a Regexp or contains a String |
| `select`, `filter`, `reject` | queries the block keeps or drops |
| `first`, `last`, `size` | as on an Array |
| `n_plus_ones` | one collection per N+1 |

Each query has:

- `sql`, `sql_without_comments` and `binds`
- `name` (`"User Load"`)
- `operation`: `:select`, `:insert`, `:update`, `:delete` or `:other`
- `tables`, and `write_tables` (the tables it writes)
- `fingerprint`: the SQL with values replaced by `?`
- `backtrace`, and `source` (its first line)
- `read?`, `write?` and `cached?`

A failing expectation on the collection prints the same listing as the
matchers. To check for no queries, use `not_to query` or `size`: RSpec cuts
the listing short in `be_empty`'s message.

```ruby
expect(capture_queries { user.name }.size).to eq 0
```


## Ignored queries

Some queries aren't really the block's, so they don't count:

| entry | ignores |
|---|---|
| `:schema` | ActiveRecord's schema lookups |
| `:transaction` | BEGIN, COMMIT, ROLLBACK and savepoints |
| `:cached` | query-cache hits, which never reach the database |

`RSpec::Query.ignore` is that list. Add a `Regexp` to ignore app noise, or
remove an entry to count it. Unlike patterns elsewhere, these Regexps see the
SQL with its comments, so they can match a query-log tag.

```ruby
# spec/spec_helper.rb
RSpec::Query.ignore << /pg_try_advisory_lock/
RSpec::Query.ignore.delete(:cached)
```

A change lasts for the scope that made it: an example (or `before(:each)`), a
group and its nested groups (`before(:context)`), or the whole suite (load time,
such as `spec_helper.rb`, or `before(:suite)`).

A `load_async` query that runs on a background executor counts in the block
that uses its result, not the one that started it. Rails' own query
assertions see it the same way.


## make_queries

`make_queries` is `query` under another name, for example groups that define
their own `query`. It takes the same targets, counts and chains, and its
argument errors say `make_queries`.

```ruby
RSpec.describe SearchQuery do
  let(:query) { SearchQuery.new("ada") }

  it "reads users once" do
    expect { query.results }.to make_queries(users: 1)
  end
end
```

A `let(:query)`, `subject(:query)`, `def query` or an included helper named
`query` shadows the matcher. You'll see
`wrong number of arguments (given 1, expected 0)`, or, with no arguments, an
error that starts "You must pass an argument rather than a block". Switch to
`make_queries` in that group.

Capybara defines `query` too. Wherever `query` would otherwise be Capybara's,
in feature and system specs or any group that includes `Capybara::DSL`, it's
the matcher. Your own `query` still wins.


## Compared with

rspec-query builds on a lot of good work. Features below are as each project's
README describes them, as of 2026-12; a dash means the README doesn't offer it.

| | framework | counts | tables or models | SQL pattern | writes | N+1 |
|---|---|---|---|---|---|---|
| rspec-query | RSpec | exact, range | yes | yes | yes | same call stack |
| [db-query-matchers](https://github.com/sds/db-query-matchers) | RSpec | exact, range | – | yes | yes | – |
| [rspec-sqlimit](https://github.com/nepalez/rspec-sqlimit) | RSpec | upper bound | – | yes | – | – |
| [rspec-activerecord-expectations](https://github.com/jmmastey/rspec-activerecord-expectations) | RSpec | bounds; by query type | – | – | by query type | repeated loads of a model |
| [rspec-sql](https://github.com/openfoodfoundation/rspec-sql) | RSpec | by operation and table | yes | – | by operation | – |
| [Rails QueryAssertions](https://api.rubyonrails.org/classes/ActiveRecord/Assertions/QueryAssertions.html) | Minitest | exact, or at least one | – | yes | – | – |
| [n_plus_one_control](https://github.com/palkan/n_plus_one_control) | both | constant or linear growth | – | yes | – | scaling runs |
| [Prosopite](https://github.com/charkost/prosopite) | both | – | – | – | – | same call stack |
| [Bullet](https://github.com/flyerhzm/bullet) | both | – | – | – | – | eager-loading analysis |

- **db-query-matchers** counts a block's queries with
  `make_database_queries(count: 1..3)`, filters them with `matching:`, and picks
  out writes with `manipulative:`. `make_queries` echoes its name.
- **rspec-sqlimit** prints every query on failure and, with a `with:` filter,
  marks the ones that counted. rspec-query's failure listing is that idea.
- **rspec-activerecord-expectations** counts by query type and has transaction
  matchers (`commit_a_transaction`), which rspec-query doesn't. Its
  `repeatedly_load` catches N+1s by model.
- **rspec-sql** asserts a summary of queries by operation and table, the closest
  idea to table targets. It's AGPL-licensed; rspec-query is MIT.
- **Rails' QueryAssertions** (`assert_queries_count`, `assert_queries_match`,
  Rails 7.2 and later) cover the basics with nothing to install. On Minitest,
  use them. rspec-query materializes pending transactions before the block the
  same way they do.
- **n_plus_one_control** runs a block at several data sizes and checks the query
  count stays flat. That catches N+1s a single run can miss, and it's the better
  tool when data volume is the question.
- **Prosopite** finds N+1s as the same query fingerprint from the same call
  stack; `cause_n_plus_one` uses that rule. It also has an RSpec matcher
  (`have_n_plus_one_queries`), hooks to scan every test, allow lists and a todo
  file, so reach for it to guard a whole suite.
- **Bullet** watches requests in development and tests, and also flags unused
  eager loading and missing counter caches, which rspec-query doesn't look for.


----
## Installation

```ruby
# Gemfile
group :test do
  gem "rspec-query"
end
```

In Rails, Bundler loads it; there's nothing to require. Elsewhere, add
`require "rspec/query"` to `spec_helper.rb`.


## Contributing

Yes please  :)

1. Fork it
1. Create your feature branch (`git checkout -b my-feature`)
1. Ensure the tests pass (`bundle exec rspec`)
1. Commit your changes (`git commit -am 'awesome new feature'`)
1. Push your branch (`git push origin my-feature`)
1. Create a Pull Request
