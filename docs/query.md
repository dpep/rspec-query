# query, only_query and write_to_database

[README](../README.md) · [query](query.md) · [cause_n_plus_one](n-plus-one.md) · [snapshots](snapshots.md) · [capture_queries](capture-queries.md) · [comparison](comparison.md)

`query`, `only_query` and `write_to_database` share one grammar for targets and
counts. Learn it on `query`; the other two sections cover only what differs.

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
`orders` and `users`. A tokenizer reads the tables from anything ActiveRecord
generates on sqlite, postgres and mysql; hand-written SQL is best effort. Every
failure lists each query's tables, so a misread is easy to spot, and a `Regexp`
target matches the SQL itself if you need to work around one.

A bare name matches any schema's table: `query(:users)` matches `public.users`,
and the reverse. Two different schemas never match.

A table name with a typo would make `not_to` pass whatever the block does, so
one that's close to a real table but isn't one raises:
`there's no "order" table; did you mean :orders?`. So does a String that's SQL,
such as `"INSERT INTO"`; use a `Regexp` or [`.matching`](#narrowing-with-matching)
for those. A name close to no table is allowed, so you can forbid a table you've
dropped. If a dropped table's name is too close to a real one, use a `Regexp`:

```ruby
expect { checkout }.not_to query(:legacy_orders)  # no such table, and none like it
expect { checkout }.not_to query(/\border\b/)     # one letter from orders
```

The check lists tables over connections the example already has open. It's
skipped when that can't cover every database in the app: one is unused so far,
or its transaction has failed.

A model target needs its own table. An abstract class raises, and so does an
STI subclass, whose queries look the same as its parent's. Target the table or
the STI base class instead.

In an app with more than one database, a model target matches only queries on
its own database, in any role or shard. A table name matches any database. So
when `Audit` and `AnimalAudit` both use an `audits` table in different
databases, `query(Audit)` ignores `AnimalAudit`'s queries, `query(:audits)`
matches both, and `query(Audit, AnimalAudit)` needs both.


## Counts

```ruby
expect { User.first }.to query.once
expect { checkout }.to query(Order).twice
expect { checkout }.to query(:payments).exactly(1).times
expect { checkout }.to query.at_most(4).times
expect { dashboard }.to query(:orders).at_least(1).times
expect { dashboard }.to query.between(1, 3).times
expect { dashboard }.to query(:orders).at_least(:once)
```

`exactly`, `at_least` and `at_most` also take `:once`, `:twice` and `:thrice`,
and `thrice` and `time` are chains, as in rspec-mocks.

`between` takes two Integers or a Range: `between(1, 3)` or `between(1..3)`.

A count chain takes one target, or none to count every query, and a matcher
takes one chain. For several targets, use a hash of Integers or Ranges:

```ruby
expect { checkout }.to query(users: 1, Order => 2)
expect { dashboard }.to query(orders: 1..3, /COUNT\(/ => 1)
expect { checkout }.to query(:users, payments: 1)  # a bare target means "at least once"
```

`not_to` doesn't take a count or a hash, and raises if given one: it's unclear
whether `not_to query(:users).once` means "never" or "any number but one". Say
the count you expect instead, with `to`.

Counts are per table, not per statement. One `eager_load` query joins two
tables, so it counts once for each, and per-table counts can add up to more
than the queries made. Pin the total with a chain that has no target:

```ruby
expect { Post.eager_load(:user).to_a }.to query(posts: 1, users: 1)
expect { Post.eager_load(:user).to_a }.to query.once
```

### What counts

Every query made while the block runs counts, except the ones
[`RSpec::Query.ignore`](../README.md#ignored-queries) skips: by default BEGIN,
COMMIT, ROLLBACK and savepoints, ActiveRecord's schema lookups, and query-cache
hits. That includes:

- setup that runs inside the block, such as a lazy `let`. A count higher than
  you expect usually means this; load setup first, or use `let!`.
- callbacks, `after_commit` included.
- jobs that perform inside the block, with `perform_now`, the `:inline`
  adapter, or `perform_enqueued_jobs`. A job that's only enqueued runs later,
  outside it.
- queries from other threads, such as a Capybara server's, a `Thread.new` in
  your code, or a job an earlier example left running. The listing marks them
  `(other thread)`.

A `load_async` query that runs in the background counts in the block that uses
its result, as with Rails' own query assertions, and its call site is the line
that uses it. It runs in the background only with an async query executor
configured and outside a `transaction` block. Otherwise it runs, and counts,
where `load_async` is called.


## only_query

`query` means "at least these": the block can touch other tables too.
`only_query` means "only these": it also fails if any query touches a table you
didn't list.

```ruby
expect { checkout }.to query(:users)  # passes, though checkout writes orders and payments
expect { checkout }.to only_query(:users, :orders, :payments)
expect { checkout }.to only_query(users: 1, orders: 2, payments: 1)
```

It takes the same targets and counts as `query`, so a join counts once for
each table it touches. To allow a table without requiring it, give it `0..`. A
`Regexp` target allows the queries it matches, whatever they touch.

```ruby
expect { checkout }.to only_query(:users, :orders, payments: 0..)
expect { Post.eager_load(:user).to_a }.to only_query(posts: 1, users: 1)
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
whatever it reads, use [`capture_queries`](capture-queries.md):

```ruby
expect(capture_queries { checkout }.writes.tables).to contain_exactly("orders", "payments")
```


## Narrowing with matching

`.matching` keeps only the queries whose SQL matches, then applies the targets
and counts to what's left. Use it for "queries `orders` *with* this SQL":

```ruby
expect { dashboard }.to query(:orders).matching(/status/).once
expect { checkout }.to write_to_database(:orders).matching(/UPDATE/).once
expect { checkout }.not_to query.matching("DELETE")
```

A String is a table name as a target, and a substring of the SQL in
`.matching`.

A `Regexp` target is one more thing some query must hit, so different queries
can meet the table and the pattern. `.matching` narrows first, so one query
must do both:

```ruby
# some query touches orders, and some query counts something
expect { dashboard }.to query(:orders, /COUNT\(/)

# but no single query does both
expect { dashboard }.not_to query(:orders).matching(/COUNT\(/)
```

Patterns skip SQL comments, so a query-log tag (`/*controller:posts*/`) can't
satisfy one. `.matching` takes one pattern. `only_query` doesn't take
`.matching`; a `Regexp` target allows those queries instead.


## make_queries

`make_queries` is `query` under another name, for groups that define their own
`query`. It takes the same targets, counts and chains, and its argument errors
say `make_queries`.

```ruby
RSpec.describe SearchQuery do
  let(:query) { SearchQuery.new("ada") }

  it "reads users once" do
    expect { query.results }.to make_queries(users: 1)
  end
end
```

A `let(:query)`, `subject(:query)`, `def query` or an included helper named
`query` shadows the matcher. The call fails with
`wrong number of arguments (given 1, expected 0)`, or, with no arguments, an
error that starts "You must pass an argument rather than a block".

Capybara defines `query` too, but in feature and system specs, and any group
that includes `Capybara::DSL`, `query` is the matcher. Your own `query` still
wins.

