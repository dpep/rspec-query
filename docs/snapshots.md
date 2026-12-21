# match_query_snapshot

[README](../README.md) · [query](query.md) · [cause_n_plus_one](n-plus-one.md) · [snapshots](snapshots.md) · [capture_queries](capture-queries.md) · [comparison](comparison.md)

A snapshot records every query a block makes to a file you commit, and fails
when they change:

```ruby
RSpec.describe Checkout do
  let!(:user) { User.first }

  it "charges the card" do
    expect { checkout }.to match_query_snapshot
  end
end
```

The first run writes `spec/query_snapshots/services/checkout/checkout_charges_the_card.txt`
for that example in `spec/services/checkout_spec.rb`:

```
SELECT "users".* FROM "users" WHERE "users"."id" = ? LIMIT ?
INSERT INTO "orders" (...) VALUES (?) RETURNING "id"
INSERT INTO "payments" (...) VALUES (?) RETURNING "id"
UPDATE "orders" SET "status" = ? WHERE "orders"."id" = ?
```

The run says so, with a line in its output for every file it writes:

```
Wrote query snapshot spec/query_snapshots/services/checkout/checkout_charges_the_card.txt
```

Commit it. Later runs pass while the block makes the same queries in the same
order, whatever their values.

Matchers and snapshots do different jobs. A matcher states a rule you care
about (`not_to cause_n_plus_one`, `only_query(:users, :orders)`) and fails only
when it breaks. A snapshot is the safety net under them: it fails on any change,
says which query changed, and puts the change in front of a reviewer.


## When it fails

If checkout starts counting the user's pending orders, the failure shows the
snapshot as a diff, `-` for a query the file has and `+` for one the block made,
then each added query with its binds and call site:

```
expected block to match the query snapshot spec/query_snapshots/services/checkout/checkout_charges_the_card.txt
 SELECT "users".* FROM "users" WHERE "users"."id" = ? LIMIT ?
+SELECT COUNT(*) FROM "orders" WHERE "orders"."user_id" = ? AND "orders"."status" = ?
 INSERT INTO "orders" (...) VALUES (?) RETURNING "id"
 INSERT INTO "payments" (...) VALUES (?) RETURNING "id"
 UPDATE "orders" SET "status" = ? WHERE "orders"."id" = ?
Queries added:
  * SELECT COUNT(*) FROM "orders" WHERE "orders"."user_id" = ? AND "orders"."status" = ?  [1, "pending"]  (orders)
      from app/services/checkout.rb:4
To accept the change, rerun the spec with UPDATE_QUERY_SNAPSHOTS=1 and commit the file.
```

When the change is intended, rewrite the snapshot and commit it, so the
reviewer sees the queries change next to the code that changed them:

```sh
UPDATE_QUERY_SNAPSHOTS=1 bundle exec rspec spec/services/checkout_spec.rb
```

`UPDATE_QUERY_SNAPSHOTS` rewrites every snapshot that ran and differs, so scope
the run to the specs you meant to change. Each one it rewrites is announced:
`Updated query snapshot spec/query_snapshots/...`.


## New snapshots and CI

A missing snapshot is written and passes, unless `CI` is set (and isn't `0` or
`false`), as most CI services do. There it fails instead, so a snapshot you
forgot to commit can't pass unseen. `UPDATE_QUERY_SNAPSHOTS=1` writes it even
in CI.


## What's recorded

Each line is a query's [`fingerprint`](capture-queries.md): its SQL with values
replaced by `?`, so `IN` lists and multi-row inserts read the same at any size.
In an app with more than one database, the line ends with the query's database,
as in `@animals`. Call sites aren't recorded: they move whenever a line above
them does.

The queries are the ones the [matchers count](query.md#what-counts): ignored
queries (transactions, schema lookups and query-cache hits, by default) are
left out, and setup inside the block is in.

An INSERT's columns are left out: `(...)` stands for the list and `(?)` for the
rows. Rails names every column of the table in an INSERT, so a migration that
adds one would otherwise fail the snapshots of code that didn't change. It also
means a snapshot can't tell you an INSERT sets different columns; assert that
with [`capture_queries`](capture-queries.md) or on the record. The rest of the
statement is kept, including a subquery among the values and the columns an
upsert updates.

A new column with a function for its default, such as `gen_random_uuid()`, does
change the INSERT on postgres and sqlite: Rails adds it to `RETURNING`.

Queries from other threads count too, and their order against the example's
own isn't fixed. Snapshot blocks whose queries all run on the example's thread;
for a feature or system spec, where a server thread does the work, use the
matchers.


## Naming

A snapshot is named after its example, under a directory for its spec file. To
take more than one in an example, name each:

```ruby
RSpec.describe "an order" do
  let!(:user) { User.first }

  it "checks out and refunds" do
    expect { checkout }.to match_query_snapshot("checkout")
    expect { Order.last.update!(status: "refunded") }.to match_query_snapshot("refund")
  end
end
```

Two snapshots that would share a file raise, rather than overwrite each other:
a second unnamed or same-named snapshot in one example, or two examples with the
same description in one file.

`not_to match_query_snapshot` raises: a snapshot already fails on any change. To
forbid a query, use `not_to query(...)`.

A name keeps the letters and digits of any script, lowercased, with `_` for the
rest. A description with none, or one too long for a file name (255 bytes with
`.txt`), raises and asks for a name.

Renaming an example starts a new snapshot from whatever it queries now, and
leaves the old file behind. When a run says `Wrote` for an example you only
renamed, move the old file over the new one and rerun, so the comparison isn't
skipped.

Nothing deletes a snapshot whose example is gone. To clear out stale ones,
delete `spec/query_snapshots/` and rerun the suite outside CI.
