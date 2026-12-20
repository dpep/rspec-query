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
INSERT INTO "orders" ("user_id", "total") VALUES (?) RETURNING "id"
INSERT INTO "payments" ("order_id", "amount") VALUES (?) RETURNING "id"
UPDATE "orders" SET "status" = ? WHERE "orders"."id" = ?
```

Commit it. Later runs pass while the block makes the same queries in the same
order, whatever their values.

Matchers and snapshots do different jobs. A matcher states a rule you care
about (`not_to cause_n_plus_one`, `only_query(:users, :orders)`) and fails only
when it breaks. A snapshot is the safety net under them: it fails on any change,
says which query changed, and puts the change in front of a reviewer.


## When it fails

If checkout stops writing the payment, the failure shows the snapshot as a diff,
`-` for a query the file has and `+` for one the block made, then the listing,
with any new queries marked:

```
expected block to match the query snapshot spec/query_snapshots/services/checkout/checkout_charges_the_card.txt
 SELECT "users".* FROM "users" WHERE "users"."id" = ? LIMIT ?
 INSERT INTO "orders" ("user_id", "total") VALUES (?) RETURNING "id"
-INSERT INTO "payments" ("order_id", "amount") VALUES (?) RETURNING "id"
 UPDATE "orders" SET "status" = ? WHERE "orders"."id" = ?
  - SELECT "users".* FROM "users" WHERE "users"."id" = ? LIMIT ?  [1, 1]  (users)
      from app/services/checkout.rb:3
  - INSERT INTO "orders" ("user_id", "total") VALUES (?, ?) RETURNING "id"  [1, 10]  (orders)
      from app/services/checkout.rb:4
  - UPDATE "orders" SET "status" = ? WHERE "orders"."id" = ?  ["paid", 1]  (orders)
      from app/services/checkout.rb:6
To accept the change, rerun the spec with UPDATE_QUERY_SNAPSHOTS=1 and commit the file.
```

When the change is intended, rewrite the snapshot and commit it, so the
reviewer sees the queries change next to the code that changed them:

```sh
UPDATE_QUERY_SNAPSHOTS=1 bundle exec rspec spec/services/checkout_spec.rb
```

`UPDATE_QUERY_SNAPSHOTS` rewrites every snapshot that ran and differs, so scope
the run to the specs you meant to change.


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

Some changes rewrite many lines at once. Adding a column changes every INSERT
into that table, since ActiveRecord names each column. Rerun with
`UPDATE_QUERY_SNAPSHOTS=1` and review the diff as you would a schema change.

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

Nothing deletes a snapshot whose example is gone. To clear out stale ones,
delete `spec/query_snapshots/` and rerun the suite outside CI.
