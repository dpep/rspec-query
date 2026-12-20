# query, only_query and write_to_database

[README](../README.md) · [query](query.md) · [cause_n_plus_one](n-plus-one.md) · [capture_queries](capture-queries.md) · [comparison](comparison.md)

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
whatever it reads, use [`capture_queries`](capture-queries.md):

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

