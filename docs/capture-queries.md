# capture_queries

[README](../README.md) · [query](query.md) · [cause_n_plus_one](n-plus-one.md) · [snapshots](snapshots.md) · [capture_queries](capture-queries.md) · [comparison](comparison.md)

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
| `touching(target)` | queries on a table, or on a model's table in its own databases; after `writes`, writes to it |
| `matching(pattern)` | queries whose SQL matches a Regexp or contains a String |
| `select`, `filter`, `reject` | queries the block keeps or drops |
| `first`, `last`, `size` | as on an Array |
| `n_plus_ones` | one collection per [N+1](n-plus-one.md) |

Each query has:

- `sql`, `sql_without_comments` and `binds`
- `name` (`"User Load"`)
- `operation`: `:select`, `:insert`, `:update`, `:delete` or `:other`
- `tables`, and `write_tables` (the tables it writes)
- `fingerprint`: the SQL with values replaced by `?`
- `backtrace`: the lines of your code that ran it, nearest first, relative to
  the project root (the nearest directory, from where RSpec started, that holds
  `spec/`); `source` is its first line
- `read?`, `write?` and `cached?`
- `database`: the name of the database config it ran on (`"primary"`)
- `thread`: the Thread that made it
- `run`: an id for the Rails executor run, one request or job, it was made in;
  `nil` outside one

Under transactional tests, Rails runs every role on the writer's connection, so
a replica read records the writer's `database`.

When a failure prints the collection, it shows the same
[listing](../README.md#failure-messages) as the matchers. `be_empty` cuts that
listing short, and `size` doesn't print it at all, so check for no queries with
the matcher:

```ruby
expect { user.name }.not_to query
```
