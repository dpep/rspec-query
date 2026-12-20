# capture_queries

[README](../README.md) · [query](query.md) · [cause_n_plus_one](n-plus-one.md) · [capture_queries](capture-queries.md) · [comparison](comparison.md)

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
| `n_plus_ones` | one collection per [N+1](n-plus-one.md) |

Each query has:

- `sql`, `sql_without_comments` and `binds`
- `name` (`"User Load"`)
- `operation`: `:select`, `:insert`, `:update`, `:delete` or `:other`
- `tables`, and `write_tables` (the tables it writes)
- `fingerprint`: the SQL with values replaced by `?`
- `backtrace`, and `source` (its first line)
- `read?`, `write?` and `cached?`

A failing expectation on the collection prints the same [listing](../README.md#failure-messages) as the
matchers. To check for no queries, use `not_to query` or `size`: RSpec cuts
the listing short in `be_empty`'s message.

```ruby
expect(capture_queries { user.name }.size).to eq 0
```
