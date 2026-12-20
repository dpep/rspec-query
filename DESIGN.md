# rspec-query design (v0.1)

Internal working doc. The README is written separately.

## Core abstraction

**A block's queries, captured once as a list of `Query` values.** Every matcher
does the same three things: capture the block into a `Queries` collection,
narrow it with a collection method, and compare. No other part of the gem talks
to `ActiveSupport::Notifications` or parses SQL.

```
block --Capture--> Queries[Query] --narrow--> compare --> Formatter (failure)
                        ^
                    SQL (tables, operation, fingerprint)
```

The public spine is one matcher, `query(...)`, whose argument names *what* was
queried. Two siblings take the same argument: `only_query(...)` (these and
nothing else) and `write_to_database(...)` (writes).

## Public API (complete list for v0.1)

```ruby
# any query
expect { cache.fetch(:user) }.not_to query
expect { User.first }.to query.once
expect { report.run }.to query.at_most(5).times

# at least these tables: String, Symbol, or model class (via table_name)
expect { checkout }.not_to query(:payments)
expect { checkout }.to query(Order).twice
expect { checkout }.to query(:users, :orders)          # touches each
expect { checkout }.not_to query(:payments, :refunds)  # touches neither
expect { checkout }.to query(users: 1, Order => 2)     # per-table counts
expect { report.run }.to query(orders: 1..3)

# only these tables
expect { checkout }.to only_query(:users, :orders)
expect { checkout }.to only_query(users: 1, orders: 2)  # exactly these queries

# writes (inserts, updates, deletes)
expect { profile.show }.not_to write_to_database
expect { checkout }.to write_to_database(orders: 1, payments: 1)

expect { get :index }.not_to cause_n_plus_one

queries = capture_queries { checkout }
expect(queries.tables).to contain_exactly("users", "orders")
expect(queries.writes.touching(:orders).size).to eq 1
expect(queries.map(&:sql)).to include(/FOR UPDATE/)
```

### Target grammar (shared by `query`, `only_query`, `write_to_database`)

A **target** is a String or Symbol (a table name, compared with `to_s`) or an
ActiveRecord model class (its `table_name`). Anything else raises
`ArgumentError`. Normalization lives in one function,
`RSpec::Query.table_name(target)`, which `Queries#touching` also uses.

| form | `to query` passes when | `not_to query` passes when |
|---|---|---|
| (none) | at least one query | no queries |
| `t` | some query touches `t` | no query touches `t` |
| `t1, t2` | each target is touched | no target is touched |
| `t1 => n, t2 => m` | each table's count matches (an Integer exactly, or a Range by cover) | raises |
| `t1, t2 => n` | mixed: a bare target means "at least once" | raises |

Multiple targets follow RSpec's `include` precedent: `to include(a, b)` means
all of them and `not_to include(a, b)` means none. A query counts once for a
table however often it names it (self-joins). Symbols and model classes can mix
in one hash (`users: 1, Order => 2`). The method accepts a trailing positional
Hash as well as keywords, because non-Symbol keys arrive that way.

### `query` vs `only_query`

`only_query(targets)` means `query(targets)` **plus** "no query touches an
unlisted table". Both use the same grammar, and a bare target means "at least
once" in both. So the only difference is exclusivity, and the owner's
distinction between "queries at least these" and "queries only these" maps onto
the two names exactly. A query with no tables (`SELECT 1`) touches nothing
unlisted. With a hash, `only_query` is the exact list of queries the block
makes. To allow a table without requiring it, give it a Range (`orders: 0..`).

It's a sibling, not `query(...).only`, for these reasons:

- **The strength shows up front.** `.only` trails after what can be a long hash,
  is easy to miss when reading, and is easy to drop silently in a diff. It also
  reaches back and changes what the arguments mean.
- **One matcher, one meaning.** `query(...)` never changes meaning because of a
  chain added later.
- **The negation is equally unclear either way**, so it's refused in both forms
  (below). There's nothing to win there.

`only_query` needs at least one target. `make_queries` (the alias, below) has
no `only_` twin, because `only_query` doesn't collide with `let(:query)`.

### Count chains

`once`, `twice`, `exactly(n)`, `at_least(n)`, `at_most(n)` and `times` (sugar)
come from rspec-notifications. Counts must be non-negative Integers, or the
chain raises `ArgumentError`. They apply with no target (all queries) or with
exactly one target (queries touching it). With two or more targets, or with a
hash, they raise `ArgumentError` ("use a hash for per-table counts"), because a
total across tables is ambiguous.

### Refused combinations (all `ArgumentError`)

- `not_to` with a count chain or a hash. Does it mean "never" or "any number but
  n"? This is the house rule from rspec-notifications.
- `not_to only_query(...)`. "Not (each of these and nothing else)" mixes "a
  listed table was skipped" with "an unlisted one was touched". Say which one
  you mean: `not_to query(:other)`, or a count.
- `only_query` with no targets.
- A count chain with more than one target, or with a hash.

### `write_to_database(*targets)`

This is the same matcher class with the operation filter set to writes
(`:insert`, `:update`, `:delete`). It has the same grammar, chains and refusals,
but no `only_` form in v0.1. For "writes only to orders", use
`expect(capture_queries { ... }.writes.tables).to eq ["orders"]`.

### Where the folding stops

- **Writes get a second verb, not `.writes` or `query(orders: {insert: 1})`.**
  `not_to write_to_database` reads correctly with no docs, while
  `not_to query.writes` makes the reader parse a modifier under negation. Nested
  per-operation hashes are a mini-language. Per-operation counts belong in
  `capture_queries` (`queries.writes.touching(:orders)`).
- **N+1 is its own matcher.** It asks a different question (are there repeats?)
  and takes no targets and no counts.
- **`.matching(regex)` is cut** (see below). If it's added later, it becomes one
  more filter on the same class.

### Name collision: `query`

Nothing in rspec-expectations, rspec-rails, actionpack or rack-test defines
`query` in example scope. Capybara's `def query` methods are instance methods on
its matcher classes (`capybara/rspec/matchers/have_selector.rb`), not DSL
methods. The real collision is **user code**: `let(:query)`, `subject(:query)`
and `def query` are common in GraphQL and search/query-object specs (the
graphql-ruby, mastodon and faraday specs on this machine all have one). A `let`
is defined on the example group, so it shadows `RSpec::Matchers#query` there.
`query(:users)` then raises a wrong-arity error, and a bare `query` returns the
user's value.

So there's one alias, **`make_queries`**, as the escape hatch for those groups.
It reads naturally (`not_to make_queries`, `to make_queries(users: 1)`) and
echoes db-query-matchers' `make_database_queries`, which many users already
know. `query` stays primary: it's the gem's name, it's short, and the collision
only affects groups that already use the name. The README names the symptom.

### `cause_n_plus_one`

This is a verb on the block, like `query`, `raise_error` and `change`. The
sketch's `have_n_plus_one` reads as a predicate on a value. It has no chains.
`to` is allowed, so a known N+1 can be pinned and its fix noticed.

### `capture_queries { }`

It returns a `Queries`. It's defined on `RSpec::Matchers` next to the matchers,
as in the sibling gem, so every example can use it with no setup. If the block
raises, the exception propagates.

### Cut from the sketch, and why

- **Snapshots (`match_query_snapshot`).** They need a file format, an update
  flow and cleanup of obsolete files, for output that changes whenever Arel
  does: a Rails upgrade would rewrite every snapshot at once.
  `Query#fingerprint` is a plain string, so anyone who wants snapshots can pipe
  `capture_queries { }.map(&:fingerprint)` into an existing snapshot gem.
- **`query_database`, `query_table`, `only_query_tables`, `write_to_tables`.**
  They fold into `query`, `only_query` and `write_to_database`.
- **`.on(:table)`, `.selects` and other per-operation chains.** The target
  argument already says which table, and `capture_queries` covers the long tail.
- **`.matching(regex)`.** `capture_queries` plus `include(/regex/)` covers it.
  It's the first candidate to add if users ask.
- **A `model` field.** It's derivable from `name` ("User Load"), and it would be
  a second vocabulary for what `tables` already says.
- **`duration`.** Timing inside a test suite is noise, and asserting on it
  invites flaky specs.
- **A connection field and per-database filtering.** See Multiple databases.
- **Scaling runs in the style of n_plus_one_control.** They're a different
  technique with their own setup DSL.

## Model

### `RSpec::Query::Query` (a value, `Data.define`)

| field | source |
|---|---|
| `sql` | `payload[:sql]`, as executed |
| `name` | `payload[:name]` ("User Load", "User Create", "SQL"; can be nil) |
| `binds` | `payload[:type_casted_binds]`, called first if it responds to `call` (cache hits pass a lambda; see `cache_notification_info` in `abstract/query_cache.rb`) |
| `cached` | `payload[:cached]` is true (the key is present only on cache hits) |
| `operation` | `SQL.operation(sql)`: `:select`, `:insert`, `:update`, `:delete` or `:other` |
| `tables` | `SQL.tables(sql)`: an Array of String, unique, in first-seen order |
| `fingerprint` | `SQL.fingerprint(sql)`: the normalized SQL String (not a hash, so it's readable in failures) |
| `backtrace` | app frames only, cleaned (see Call site); `[]` when there are none |

Methods: `cached?`, `read?` (`:select`), `write?` (`:insert`, `:update`,
`:delete`) and `source` (`backtrace.first`). `:other` (PRAGMA, SET, TRUNCATE,
...) counts as neither a read nor a write.

`RSpec::Query::Query` stutters, but the concept is "a query" and the file is
`query/query.rb`. One name per concept is better than a synonym.

### `RSpec::Query::Queries` (the collection)

It wraps a frozen Array and provides `include Enumerable`, `each`, `size`,
`empty?`, `[]` and `to_a`. The narrowing methods return `Queries`, so they
chain:

- `tables` returns an Array of String, unique across all the queries.
- `reads` and `writes`.
- `touching(target)` returns the queries whose `tables` include the target's
  table.
- `n_plus_ones` returns an Array of `Queries`, one per N+1 group (see the rule
  below).

`inspect` delegates to the Formatter listing, so a `capture_queries` result
prints readably when an `expect(queries)...` fails.

Matchers use only these methods. That's the seam between the data lane and the
matcher lane.

## Capture

`RSpec::Query::Capture.call(&block)` returns a `Queries`. It works in three
steps:

1. **Materialize pending transactions** on every pool that has a leased
   connection:
   `ActiveRecord::Base.connection_handler.connection_pool_list(:all).each { |p| p.active_connection?&.materialize_transactions }`.
   `active_connection?` returns the connection itself on both 7.1 and 8.1
   (`connection_pool.rb`), and `connection_pool_list(:all)` exists on both.
   This mirrors `assert_queries_count` (`activerecord/testing/query_assertions.rb`),
   which does the same for `ActiveRecord::Base.lease_connection` only. Without
   it, a transactional-fixtures test sees its lazy `BEGIN`/`SAVEPOINT` fire
   inside the block (confirmed on sqlite with AR 8.1). Ignoring `:transaction`
   hides that too, but materializing keeps the result right for users who stop
   ignoring it.
2. **Subscribe**:
   `ActiveSupport::Notifications.subscribed(callback, "sql.active_record") { yield }`.
   The subscription is global, so queries from other threads (a Capybara
   server, async loads) are captured too, as in Rails' assertions and in
   rspec-notifications. Appends go through a Mutex.
3. **Record.** The callback (`->(*, payload)`, the same shape as Rails'
   `SQLCounter#call`) runs synchronously on the querying thread, so it reads
   `caller` there. It drops ignored payloads before building a `Query`, so
   noise is never parsed.

`load_async` results are instrumented through `FutureResult::EventBuffer` and
flushed on the thread that consumes them (`future_result.rb`), so they're
captured. Their backtrace is wherever the result was consumed.

### Ignored by default

`RSpec::Query.ignore` is a plain mutable Array. It defaults to
`[:schema, :transaction, :cached]`:

| entry | drops |
|---|---|
| `:schema` | `payload[:name] == "SCHEMA"` (PRAGMA and pg_attribute reflection, type-map loads) |
| `:transaction` | `payload[:name] == "TRANSACTION"`: BEGIN, COMMIT, ROLLBACK, SAVEPOINT and RELEASE (`abstract/savepoints.rb`, and each adapter's `begin_db_transaction`) |
| `:cached` | `payload[:cached]` (query-cache hits, which aren't a database round trip) |
| a `Regexp` | `payload[:sql]` matches; use this for app noise such as advisory locks and feature flags |

```ruby
RSpec::Query.ignore << /pg_try_advisory_lock/   # app noise
RSpec::Query.ignore.delete(:cached)             # count cache hits
```

Any other kind of entry raises `ArgumentError` at capture time. A single list
holds a single concept ("queries that don't exist for this gem") in place of
three booleans plus a regex list. Rails filters the same three things:
`SQLCounter#call` skips `cached` queries and drops `name == "SCHEMA"`, and its
`materialize_transactions` call handles the lazy BEGIN. This list is the whole
configuration surface, so there's no `configure` block for a single setting.

### Call site

The callback cleans `caller` with a single module-level
`ActiveSupport::BacktraceCleaner.new`, plus two additions:

- A silencer for this gem's own `lib/` directory. It's needed when the gem is
  loaded from a path, as in our own specs. Installed gems are already silenced
  by the default gem silencer.
- A filter that strips the `Dir.pwd + "/"` prefix, to keep display paths short.

`BacktraceCleaner.new` silences gems, stdlib and `<internal:` frames (see
`initialize` in `active_support/backtrace_cleaner.rb`, 7.1 through 8.1). What
remains is app code and spec files. Use `clean(caller)`: `clean` exists on 7.1
and later, while `first_clean_frame` and `clean_locations` are 8.x only.

Don't use `Rails.backtrace_cleaner`. It's `:nodoc:` and needs Rails loaded.
Worse, its `APP_DIRS_PATTERN` (`railties/lib/rails/backtrace_cleaner.rb`) keeps
`test/` but silences `spec/`, so a query issued straight from an example would
get no call site.

The cost is one `caller` per captured query, and only inside matcher blocks.
That's fine for tests; measure before optimizing it.

## SQL analysis: a tokenizer, not pg_query

`RSpec::Query::SQL` exposes three module functions, `tables(sql)`,
`operation(sql)` and `fingerprint(sql)`. All three are built on one private
`tokenize(sql)` (StringScanner).

Why not pg_query: it's a native extension that only parses the Postgres
dialect. That's a heavy dependency for a test helper, and it would leave sqlite
and mysql on a second code path. The ActiveRecord SQL this gem sees is regular
enough for a tokenizer, and one tokenizer covers all three adapters.

**Tokens** are quoted identifiers (`"x"`, `` `x` ``, `[x]`), unquoted words,
string literals (`'...'` with `''` escapes, and `E'...'`), numbers,
placeholders (`?`, `$1`, `:name`) and punctuation. Comments (`/* */` and `--`)
are dropped first. This matters because Rails query-log tags arrive as
comments. There's no dialect switch: `"..."` is always an identifier, since
AR's mysql adapter quotes identifiers with backticks and strings with single
quotes.

**tables** walks the token stream with a paren stack:

- After `FROM`, `JOIN`, `INTO` or `UPDATE` (and so `DELETE FROM`), take the next
  identifier, joining `a . b` into `"a.b"` (the schema is kept as written). Then
  follow `,` for comma joins, skipping `AS alias` and bare aliases.
- Skip `LATERAL` and `ONLY`. An identifier followed by `(` is a function
  (`generate_series(...)`), not a table.
- A `(` followed by `SELECT` or `WITH` opens a subquery, which is scanned
  normally. Any other `(` opens an expression, and a `FROM` inside it is ignored
  (`EXTRACT(year FROM x)`, `SUBSTRING(x FROM 1)`, `TRIM(... FROM x)`).
- `IS [NOT] DISTINCT FROM` isn't a table position.
- For `WITH [RECURSIVE] name AS (...)`, collect the CTE names and remove them
  from the result. AR quotes the definition but not the reference, as in
  `WITH "p" AS (...) ... JOIN p` (seen on sqlite).

**operation** is the first keyword. For `WITH ...` it's the first keyword after
the CTE list closes at depth 0. Writable CTEs (`WITH d AS (DELETE ...) SELECT`)
report `:select`; that's accepted.

**fingerprint** turns literals and placeholders into `?`, turns a paren group
that holds only `?`s into `(?)`, collapses repeated `(?)` groups after `VALUES`
into one, and squishes whitespace. Case is kept. This is needed because
`insert_all` inlines literals (`VALUES ('c'), ('d')` on sqlite with AR 8.1), and
`includes` emits `IN (?, ?)` lists whose length varies.

**Accuracy bar.** It must be exact for everything Arel emits on sqlite,
postgres, and mysql2/trilogy: `where`, `joins`, `includes`/`preload`/`eager_load`,
subqueries (`where(id: Post.select(...))`), `.with` CTEs, `insert_all`,
`upsert_all`, `update_all`, `delete_all`, `exists?`, `count` and `pluck`.
Hand-written SQL with joins, subqueries, CTEs and comma joins is covered by the
corpus specs. Anything beyond that is best effort.

**Failure mode.** The tokenizer is total: it never raises, and the worst case
is `tables == []`. There's no "unparsed" flag, because nothing would branch on
it. Every failure message lists each query with its tables, so a misparse shows
up as `[]` next to SQL a human can read. `SELECT 1` legitimately has no tables.

## N+1 rule

`Queries#n_plus_ones` groups the **reads** by `[fingerprint, backtrace]`, and
every group of size 2 or more is an N+1.

- **The full cleaned backtrace, not the first frame.** Every iteration of a loop
  has an identical stack, so grouping by the whole stack loses no detections.
  It also stops two different callers of one shared helper line from being
  lumped together. Prosopite keys on the call stack for the same reason.
- **No app frames.** `backtrace == []` is just another key, so those queries
  group by fingerprint alone. No special case is needed.
- **Reads only.** Writes in a loop are often deliberate, and flagging them would
  make `not_to cause_n_plus_one` noisy.
- **Cached hits** are already excluded by the default ignore list.
- **The threshold is 2, fixed.** Test data is small, and any repeat of the same
  query from the same stack is the definition of an N+1. There's no config for
  it until someone shows a false positive that the stack key doesn't already
  prevent.
- **Queries issued directly from the example count** (`2.times { User.find(1) }`),
  because spec frames are app frames. That's an N+1 the author wrote.

## Failure messages

These follow the sibling gem's style: a `description` sentence, then every
captured query, with the ones that caused the failure marked `*`. The listing
comes from one place, `Formatter.list(queries, marked:)`. Each line shows the
query's binds (when there are any) and its tables, and a `from` line shows its
`source`.

```
expected block not to query "payments", but 1 of 3 queries did
  - SELECT "users".* FROM "users" WHERE "users"."id" = ? LIMIT ?  [1, 1]  (users)
      from app/controllers/checkout_controller.rb:12
  * SELECT "payments".* FROM "payments" WHERE "payments"."user_id" = ?  [1]  (payments)
      from app/services/charge.rb:40
  - INSERT INTO "orders" ("user_id") VALUES (?)  [1]  (orders)
      from app/services/checkout.rb:18
```

With a hash or `only_query`, a per-table summary comes before the listing:

```
expected block to only query "users" 1 time and "orders" 2 times
  users: 1 (ok)
  orders: 3 (expected 2)
  payments: 1 (not listed)
  ...listing, with the orders and payments queries marked...
```

N+1 groups show their full backtrace, which is short after cleaning:

```
expected block not to cause N+1 queries, but found 1:
  3x SELECT "posts".* FROM "posts" WHERE "posts"."user_id" = ?
      from app/views/users/index.html.erb:5
           app/controllers/users_controller.rb:8
```

When the block made no queries, the message ends `..., but no queries were made`.
Listings aren't truncated: a failure is exactly when you need them.

## Multiple databases

v0.1 captures queries on every connection. `sql.active_record` is global, and
materialization covers every pool with a leased connection. There's no
per-database filter and no connection field. Table names already tell most
databases apart, and the payload's `connection` (`connection.pool.db_config.name`)
can become a field later without changing anything else.

## Configuration surface

`RSpec::Query.ignore`. That's all.

## Tests

- **`spec/sql_spec.rb`** is a pure string corpus with no database. Each case is
  a SQL string plus the expected `tables`, `operation` and `fingerprint`,
  written in sqlite (`"x"`, `?`), postgres (`"x"`, `$1`) and mysql
  (`` `x` ``, `?`) styles. The corpus covers:
  - joins, subqueries, and comma joins
  - CTEs, including RECURSIVE and multiple CTEs
  - schema-qualified names and query-log comments
  - `EXTRACT(... FROM ...)`, `IS DISTINCT FROM`, and functions in FROM
  - `INSERT ... ON CONFLICT` and `insert_all` literal VALUES
  - `UPDATE ... FROM` and `DELETE ... USING`
- **The core and the matchers are tested on sqlite `:memory:`.**
  `spec/support/database.rb` defines users, posts, comments, orders and
  payments with associations. One example group runs inside a transaction, so
  materialization is exercised.
- **`spec/adapters_spec.rb`** runs a fixed list of real AR operations through
  `capture_queries` and asserts their `tables` and `operation`. It always runs
  on sqlite, and on postgres or mysql when `DATABASE_URL` is set. CI has one job
  per server with a `postgres` or `mysql` service container (Ruby 3.4, AR 8.1).
  It earns its place: correct tables on real adapter output is the gem's central
  claim, and the corpus can only approximate it.
- **CI matrix:** Ruby 3.2, 3.3, 3.4 and 4.0 on the default Gemfile (AR 8.1),
  plus `gemfiles/activerecord_7.1.gemfile`, `activerecord_7.2.gemfile` and
  `activerecord_8.0.gemfile` on Ruby 3.3. AR 7.1's sqlite adapter requires
  `sqlite3 ~> 1.4` and 8.x requires `>= 2.1`, so move `sqlite3` out of the
  gemspec's dev dependencies and into each Gemfile. Add `pg` and `mysql2` to a
  Gemfile group used by the adapter jobs.

## File layout

```
lib/rspec-query.rb                  require "rspec/query"
lib/rspec/query.rb                  requires; RSpec::Query.ignore, .capture, .table_name(target)
lib/rspec/query/version.rb
lib/rspec/query/sql.rb              SQL.tables / .operation / .fingerprint
lib/rspec/query/query.rb            Query (Data.define), from_payload
lib/rspec/query/queries.rb          Queries collection, n_plus_ones
lib/rspec/query/capture.rb          subscription, ignore filter, cleaner, materialize
lib/rspec/query/formatter.rb        failure listing
lib/rspec/query/query_matcher.rb    query / make_queries / only_query / write_to_database
lib/rspec/query/n_plus_one_matcher.rb
lib/rspec/query/matchers.rb         RSpec::Matchers DSL methods + capture_queries
```

There are two matcher classes and no base class. All they share is the block
protocol plus `RSpec::Query.capture`, a few lines each, which is cheaper
duplicated than abstracted. `QueryMatcher` holds the target grammar, the
counts, exclusivity (`only_query`) and the operation filter. That's the
essential complexity of the gem's surface, kept in one file.

## Build lanes

**The seam** is the `Query` fields, the `Queries` methods,
`RSpec::Query.table_name(target)` and the three `SQL` signatures. Two small
bootstrap commits land first, so every lane codes against real constants:

1. Lane A lands `sql.rb` with naive bodies: `tables` scans
   `FROM|JOIN|INTO|UPDATE "(\w+)"`, `operation` is the first word, and
   `fingerprint` squishes whitespace.
2. Lane B lands `query.rb`, `queries.rb` and `table_name` with their fields and
   methods, plus `spec/support/database.rb`.

**Lane A: SQL analysis.** Owns `lib/rspec/query/sql.rb`, `spec/sql_spec.rb`
and `spec/adapters_spec.rb`. It's pure Ruby with no AR. Once Lane B's capture
lands, Lane A finishes with the adapter spec and the Gemfile group for the
pg/mysql CI jobs.

**Lane B: capture and data.** Owns `lib/rspec/query.rb`, `query.rb`,
`queries.rb` (including `n_plus_ones`), `capture.rb`,
`spec/support/database.rb`, `spec/capture_spec.rb` and `spec/queries_spec.rb`.
It also owns the changes to the gemspec, the Gemfile, `gemfiles/` and
`.github/workflows/ruby.yml`.

**Lane C: matchers and output.** Owns `formatter.rb`, `query_matcher.rb`,
`n_plus_one_matcher.rb`, `matchers.rb`, `spec/query_matcher_spec.rb` and
`spec/n_plus_one_matcher_spec.rb`. It codes against `RSpec::Query.capture` and
`Queries`. Until capture lands, it can unit-test the matchers by stubbing
`RSpec::Query.capture` to return a hand-built `Queries`.

**Integration.** Lanes A and B are independent once the bootstrap commits land.
Lane C's end-to-end specs need Lane B. `n_plus_ones` is only correct with Lane
A's real fingerprint, so Lane B's specs for it should use SQL that differs only
in bind values, which the naive fingerprint already handles.
