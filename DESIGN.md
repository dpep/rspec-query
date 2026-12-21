# rspec-query design

Internal working doc: how the gem is built and why. The README and [docs/](docs/) are the user guide.

## Core abstraction

**A block's queries, captured once as a list of `Query` values.** Every matcher
does the same three things: capture the block into a `Queries` collection,
narrow it with a collection method, and compare. No other part of the gem talks
to `ActiveSupport::Notifications` or parses SQL.

```
block --Capture--> Queries[Query] --narrow--> compare --> Formatter (failure)
                        ^
                    SQL (tables, write_tables, operation, fingerprint)
```

The public spine is one matcher, `query(...)`, whose argument names *what* was
queried. Two siblings take the same argument: `only_query(...)` (these and
nothing else) and `write_to_database(...)` (writes).

## Public API

```ruby
# any query
expect { cache.fetch(:user) }.not_to query
expect { User.first }.to query.once
expect { report.run }.to query.at_most(5).times
expect { report.run }.to query.between(2..3).times

# at least these: a table (String or Symbol), a model, or a Regexp over the SQL
expect { checkout }.to query(Order).twice
expect { checkout }.to query(:users, :orders)          # touches each
expect { checkout }.not_to query(:payments, :refunds)  # touches neither
expect { checkout }.to query(users: 1, Order => 2)     # per-table counts
expect { report.run }.to query(orders: 1..3, /COUNT\(/ => 1)
expect { checkout }.to query(:orders).matching(/UPDATE/).once

# only these tables
expect { checkout }.to only_query(:users, :orders)
expect { checkout }.to only_query(users: 1, orders: 2)

# writes
expect { profile.show }.not_to write_to_database
expect { checkout }.to write_to_database(orders: 1, payments: 1)

# N+1
expect { get :index }.not_to cause_n_plus_one
expect { get :index }.not_to cause_n_plus_one.on(:comments).matching(/post_id/)

# snapshot
expect { checkout }.to match_query_snapshot
expect { refund }.to match_query_snapshot("refund")

# raw queries
queries = capture_queries { checkout }
expect(queries.tables).to contain_exactly("users", "orders")
expect(queries.writes.touching(:orders).size).to eq 1
```

### Targets (shared by `query`, `only_query`, `write_to_database`)

A target normalizes to a **key**: a table name, or a `Regexp` kept as a pattern.

- A String or Symbol is a table name (`to_s`).
- A model is its `table_name`, on its own database: any database its class
  connects to, in any role or shard. A model with no table (an abstract class) raises,
  and so does an STI subclass that shares its base class's table: the STI type
  is a bind, so a query on `Car` looks exactly like one on `Truck`. The error
  names the table to use instead.
- A `Regexp` matches `sql_without_comments` (see SQL analysis), so query-log
  tags can't satisfy it.
- Anything else raises `ArgumentError`, and so does a String that can only be SQL
  (whitespace, a paren, `*`, or a bare statement keyword). A typo of a real
  table raises too: see Table typos.

Table targets normalize through `RSpec::Query.table(target)` to a `Table`
(a name, and a model's databases or nil for any), which `Queries#touching` and
`Query#touches?` also use. Every table comparison goes through
`RSpec::Query.same_table?`: names match when they're equal, or when one side is
schema-qualified and its last segment equals the other's bare name. Two
different schemas never match.

| form | `to` passes when | `not_to` passes when |
|---|---|---|
| (none) | at least one query | no queries |
| `t` | some query hits `t` | no query hits `t` |
| `t1, t2` | each target is hit | no target is hit |
| `t1 => n, t2 => m` | each target's count matches (Integer exactly, Range by cover) | raises |
| `t1, t2 => n` | mixed: a bare target means "at least once" | raises |

Multiple targets follow RSpec's `include`: `to include(a, b)` means all of them
and `not_to include(a, b)` means none. Counts are per target: a query counts
once for each table it names, so one joined query counts for both tables. The
method accepts a trailing positional Hash, because non-Symbol keys arrive that
way.

### `query` vs `only_query`

`only_query(targets)` means `query(targets)` **plus** "every query is listed". A
query is listed when it matches a listed pattern, or when every table it names
is listed. A query with no tables is listed only if it's a read (`SELECT 1`);
`PRAGMA`, `SET` and unparsed statements are unlisted. To allow a table without
requiring it, give it a Range (`orders: 0..`).

With a hash, `only_query` gives per-table counts, not a statement count: one
`eager_load` query satisfies `only_query(posts: 1, users: 1)`. A statement
count is `query.once`.

It's a sibling, not `query(...).only`:

- **The strength shows up front.** `.only` trails after what can be a long hash,
  is easy to miss when reading and to drop in a diff, and reaches back to change
  what the arguments mean.
- **One matcher, one meaning.** `query(...)` never changes meaning because of a
  chain added later.
- **The negation is unclear either way**, so it's refused in both forms.

`only_query` needs at least one target, and doesn't take `.matching` (a
`Regexp` target allows those queries instead).

### Chains

`once`, `twice`, `thrice`, `exactly(n)`, `at_least(n)`, `at_most(n)` and `times`
or `time` (sugar) follow rspec-mocks, and so do the counts `:once`, `:twice` and
`:thrice`; `between(min..max)` (or `between(min, max)`) is the range, as
`query(users: min..max)` is in the hash. Counts are non-negative Integers. A count chain
applies with no target (all queries) or one target. With more targets, or a
hash, it raises and suggests the hash.

`.matching(pattern)` narrows the queries before targets and counts apply. A
`Regexp` matches; a String matches as a substring. Both see
`sql_without_comments`.

**Each chain is used once.** A second count, a second `.matching`, or a second
`.on` would silently replace the first, so each raises and says what to write:

- two counts forming a range: `between(min..max)`
- two counts meeting at one number: `exactly(n)`
- two counts bounding the same side: the stricter one
- two counts that can't both hold: one count
- two patterns: one lookahead Regexp
- two `.on` calls: one `.on` with every target

### Table typos

`not_to query(:order)` would pass whatever the block does. So once the block has
run, `TableNames.refuse_typos!` checks each table name no query touched, for
both matcher classes and `Queries#touching`. It raises only when the name is a
near miss of a real table: its `tableize` is a table (`person`), or SpellChecker
suggests one within two edits (`paymnets`). SpellChecker alone would refuse
`order_items` and `orders_v2` as `orders`, and those are names people forbid
after dropping a table. A name close to nothing passes, and so do a
schema-qualified name, a bare name that's a table in another postgres schema,
and any name a query touched (a temp table). A `Regexp` targets the rest.

**The tables come from `connection.data_sources`**, asked of every writing pool.
A false refusal breaks a good spec, so anything short of the full, current list
skips the check:

- **Not loaded models.** They autoload lazily, so the list, and with it the
  verdict, would depend on which specs ran first.
- **Not the schema cache.** It has no public reader for its table list, and it's
  stale for a table created mid-suite.
- **No connection is opened or waited for.** A pool is asked only if this thread
  holds one of its connections, one is idle, or fixtures pinned one, so
  `with_connection` does what the app's next query would. A database the suite
  hasn't used, or that's down, has none.
- **Every database or none.** The name could be a table in the one that's
  missing, including one whose abstract class hasn't autoloaded.
- **Transactions are left alone.** Listing is one catalog SELECT. In an aborted
  postgres transaction it raises, which skips the check and leaves the rollback
  to the test.
- **It isn't counted.** A compound runs one matcher in another's block, so
  `Capture.uncounted` hides the listing from this gem even when `:schema` isn't
  ignored. Other subscribers see it named "SCHEMA".
- **Real names are listed once**, then remembered. Only a name that's no table
  lists again.

### Refused combinations (all `ArgumentError`)

- `not_to` with a count or a hash: "never" or "any number but n"?
- `not_to only_query(...)`, which mixes "a listed table was skipped" with "an
  unlisted one was touched". Say which: `not_to query(:other)`, or a count.
- `only_query` with no targets, or with `.matching`.
- A count chain with several targets or a hash.
- A second count, `.matching` or `.on`.
- Abstract-class and STI-subclass targets.
- A table name that's SQL, or a typo of a real table.
- `cause_n_plus_one(targets)`; the error points at `.on`.
- A value instead of a block (`expect(x).to query`).
- `not_to match_query_snapshot`: a snapshot already fails on any change.
- Two snapshots that resolve to one file in a run.

Every refusal says what to write instead.

### `write_to_database(*targets)`

The same matcher class, scoped to writes. A write is any statement with
`write_tables`: INSERT, UPDATE, DELETE, TRUNCATE, and a writable CTE inside a
SELECT. A table target counts only statements that **write** it, so
`DELETE FROM posts WHERE user_id IN (SELECT id FROM users)` is a write to
`posts`, not `users`. Same grammar, chains and refusals; no `only_` form. For
"writes only to orders", use `capture_queries { ... }.writes.tables`.

### Where the folding stops

- **Writes get a second verb, not `.writes` or `query(orders: {insert: 1})`.**
  `not_to write_to_database` reads correctly with no docs, while
  `not_to query.writes` makes the reader parse a modifier under negation.
  Per-operation counts belong in `capture_queries`.
- **N+1 is its own matcher.** It asks a different question (are there repeats?)
  and takes no counts. `.on(*targets)` and `.matching` narrow which N+1s count.

### Name collision: `query`

`query` collides in two places:

- **Capybara.** `Capybara::DSL` defines `query` (it's in `NODE_METHODS`), and
  capybara/rspec and rspec-rails include it into feature and system groups
  after `RSpec::Matchers`. In `before(:suite)`, when every group's includes are
  final, the gem includes `CapybaraQuery` into each group whose `query` is owned
  by `Capybara::DSL`. Keying on the owner, not the spec type, covers
  `Capybara::DSL` included anywhere and leaves a user's own `query` alone.
- **User code.** `let(:query)`, `subject(:query)` and `def query` are common in
  GraphQL and query-object specs. A `let` is defined on the group itself, so it
  always wins: `query(:users)` raises
  `wrong number of arguments (given 1, expected 0)`, and a bare `query` returns
  the user's value.

**`make_queries`** is `query` for those groups. It's a method, not an alias,
so it can pass its own name to `QueryMatcher` and its refusals say
`make_queries`; failure messages describe the expectation as "query". It reads
naturally (`not_to make_queries`) and echoes db-query-matchers' `make_database_queries`.
`query` stays primary: it's the gem's name and it's short. `only_query` needs
no twin, since nothing else defines it.

### `cause_n_plus_one`

A verb on the block, like `query`, `raise_error` and `change`. `to` is allowed,
so a known N+1 can be pinned and its fix noticed. When the listing shows repeats
that didn't count, the message says why, so it doesn't look like a
contradiction: "N identical queries came from different call stacks, databases or requests".
When nothing repeats, it says the pin can go. That's conditional ("if the N+1 is
fixed"), since a setup with one row repeats nothing either.

### `match_query_snapshot(name = nil)`

The safety net under the matchers: they state rules, a snapshot fails on any
change and says which query changed. It's `capture` plus a file, with no new
model:

- **The file** is `Query#fingerprint` per line, in order, with the listing's
  ` @database` suffix in an app with more than one. Values, call sites and
  binds are left out: they churn without the queries changing. Order is kept:
  a reordered block is a different block. The queries are those `capture`
  keeps, so `RSpec::Query.ignore` applies.
- **Elided from an INSERT: its column list, rows and `RETURNING`**, as
  `INSERT INTO "orders" (...) VALUES (?)`. Adding a column to a table must not
  change the snapshot of code that didn't change, and ActiveRecord fills all
  three from the table. It names every column (`partial_inserts` is off since
  7.0's defaults). The rows follow the columns: mysql inlines `NULL`, and
  `DEFAULT` or `CURRENT_TIMESTAMP` can fill one. `RETURNING` lists each column
  with a function default on postgres and sqlite. That clause is dropped, not
  elided, since a table with nothing to return has none. The cost is that an
  INSERT setting different columns looks the same. `SQL.elide_insert` does it
  to the fingerprint when the file is rendered; `fingerprint` itself keeps
  everything, for the N+1 rule.
- **Kept: everything the code chose.** A row holding a subquery reads other
  tables. An upsert's conflict target and update list decide which rows change
  and how, and ActiveRecord builds them from the keys the call passes, not from
  the table. `RETURNING` on an UPDATE or DELETE, or on an INSERT inside a CTE,
  was written by hand.
- **The path** is `spec/query_snapshots/<spec path under spec/, minus
  _spec.rb>/<slug>.txt`, under the project root `Capture` already finds. The
  slug is the name if given, else the example's full description: its letters
  and digits in any script, lowercased, `_` between, composed to NFC. macOS
  finds a file by either form of an accent and Linux only by the exact bytes,
  so one form has to be written. A slug that's empty, or over 255 bytes with
  `.txt`, raises before the block runs. Truncating would let two names meet, and
  a hash would say nothing in review. One
  directory, mirroring the spec tree, keeps snapshots out of the spec
  directories and lets a reviewer see them as a group.
- **Collisions raise**: each path is claimed by one example per run (a
  retried example claims again). jest and insta number repeats instead, but a
  number shifts when calls are reordered, and a name reads better in review.
- **Writing.** A missing file is written and passes, except when `CI` is set
  and isn't `0` or `false` (jest's rule); then it fails, so a forgotten commit
  can't pass. `UPDATE_QUERY_SNAPSHOTS` rewrites any that differ, CI or not. An
  env var, because RSpec has no hook for a custom CLI flag; scoped to this gem
  so it doesn't also rewrite another snapshot gem's files.
- **Every write is announced**, `Wrote` or `Updated`, because a renamed example
  records whatever it queries now and passes. It goes through
  `RSpec.configuration.reporter.message`, so each formatter places it: a line in
  progress and documentation output, an entry in json's `messages`. Printing to
  stdout would corrupt json. Formatters that drop messages (`failures`) drop it.
- **The failure** is the whole file as a diff (`-` in the file, `+` made now),
  then the added queries with their binds, tables and call sites. The rest of
  the listing would repeat the diff, with `-` as a bullet beside `-` as a
  removal. A whole-file diff stays short: a snapshot is one block's queries.

`SQL.fingerprint` and `SQL.elide_insert` are the snapshot format: a change to
either rewrites users' snapshots, so it's a CHANGELOG entry telling them to
update.

### `capture_queries { }`

Returns a `Queries`. It's defined on `RSpec::Matchers` next to the matchers, so
every example can use it with no setup. If the block raises, the exception
propagates.

### Not included, and why

- **Deleting stale snapshots.** Nothing knows which examples a partial run
  skipped, so an orphan can't be told from an unrun snapshot. Delete
  `spec/query_snapshots/` and rerun the suite instead.
- **Per-operation chains (`.selects`) and `.on` for `query`.** The target
  argument already says which table, and `capture_queries` covers the long tail.
- **A `model` field.** Derivable from `name` ("User Load"), and a second
  vocabulary for what `tables` already says.
- **`duration`.** Timing inside a test suite is noise.
- **A role or shard field.** See Multiple databases.
- **Scaling runs in the style of n_plus_one_control.** A different technique
  with its own setup DSL.
- **Counting `load_async` work that runs on an executor inside the block.**
  See Capture.

## Model

### `RSpec::Query::Query` (a value, `Data.define`)

| field | source |
|---|---|
| `sql` | `payload[:sql]`, as executed |
| `sql_without_comments` | `SQL.strip_comments(sql)`; what patterns match |
| `name` | `payload[:name]` ("User Load", "SQL"; can be nil) |
| `binds` | `payload[:type_casted_binds]`, called first if it responds to `call` (cache hits pass a lambda) |
| `cached` | `payload[:cached]` is true |
| `operation` | `SQL.operation(sql)`: `:select`, `:insert`, `:update`, `:delete` (including TRUNCATE) or `:other` |
| `tables` | `SQL.tables(sql)`: every table named, unique, first-seen order |
| `write_tables` | `SQL.write_tables(sql)`: the tables the statement writes |
| `fingerprint` | `SQL.fingerprint(sql)`: normalized SQL, readable in failures |
| `backtrace` | app frames only, cleaned (see Call site) |
| `database` | `payload[:connection].pool.db_config.name` ("primary", "animals"); nil when the payload has no connection |
| `thread` | the `Thread` that ran it |
| `run` | the Rails executor run (one request or job) it ran in, as an id; nil outside one (see N+1 rule) |

Methods:

- `write?` is `write_tables.any?`, so a writable CTE makes a SELECT a write.
  `operation` stays the leading statement, for display.
- `read?` is a `:select` that isn't a write. `:other` (PRAGMA, SET, DDL) is
  neither.
- `cached?`, `source` (`backtrace.first`).
- `call_stack` is `backtrace.uniq`; the N+1 rule groups on it.
- `touches?(target, writes:)` compares against `tables`, or `write_tables` for
  writes, through `same_table?`, and for a model checks the database too.

`RSpec::Query::Query` stutters, but the concept is "a query". One name per
concept beats a synonym.

### `RSpec::Query::Queries` (the collection)

It wraps a frozen Array: `Enumerable`, `each`, `size`, `empty?`, `[]`, `last`
and `to_a`. Narrowing methods return `Queries`, so they chain: `reads`,
`writes`, `touching(target)`, `matching(pattern)`, `select`/`filter` and
`reject`.

After `writes`, the collection is in write mode: `tables` and `touching` mean the
tables written. `n_plus_ones` returns an Array of `Queries`, one per N+1 group.

`inspect` delegates to the Formatter listing, so a failing
`expect(queries)...` prints readably. RSpec truncates that listing in
`be_empty`'s message, so the docs steer to `size` or `not_to query`.

## Capture

`RSpec::Query::Capture.call(&block)` returns a `Queries`:

1. **Materialize pending transactions** on every pool with a leased connection,
   as `assert_queries_count` does for the primary connection. Without it, a
   transactional-fixtures test sees its lazy `BEGIN`/`SAVEPOINT` fire inside
   the block.
2. **Subscribe** to `sql.active_record` for the block. The subscription is
   global, so queries from other threads (a Capybara server) are captured too,
   as in Rails' assertions. Appends go through a Mutex.
3. **Record.** The callback runs on the querying thread, so it reads `caller`,
   the thread and the executor run there. It drops ignored payloads before
   building a `Query`, so noise is never parsed.

Capturing every thread is on purpose: a Capybara server's queries must count.
The cost is that a leftover thread (an `:async` job from the previous example)
counts too, so the listing marks every query from a thread other than the
current one `(other thread)`. Counting doesn't change.

**`load_async`** results are instrumented through `FutureResult::EventBuffer`
and flushed on the thread that consumes them. A query counts in the block that
uses its result. One that runs on an executor inside the block and isn't used
there isn't counted, which matches Rails' own assertions.

### Ignored by default

`RSpec::Query.ignore` is a plain mutable Array, defaulting to
`[:schema, :transaction, :cached]`:

| entry | drops |
|---|---|
| `:schema` | `payload[:name] == "SCHEMA"` |
| `:transaction` | `payload[:name] == "TRANSACTION"`: BEGIN, COMMIT, ROLLBACK, SAVEPOINT, RELEASE |
| `:cached` | `payload[:cached]` |
| a `Regexp` | `payload[:sql]` matches, comments included, so a query-log tag can be ignored |

Any other entry raises `ArgumentError` before the block runs. One list holds
one concept ("queries that don't exist for this gem") in place of three
booleans plus a regex list. Rails filters the same three things.

A change lasts for the scope that made it: an example (or `before(:each)`), a
group and its nested groups (`before(:context)`), or the whole suite (load time,
or `before(:suite)`). An `around` hook restores the list after every example.
For groups, a reporter listener registered in `before(:suite)` saves the list
on `example_group_started` and restores it on `example_group_finished`. Config
`:context` hooks would be simpler but run for top-level groups only; the
reporter's group events wrap every group's hooks, nested groups included. This
list is the whole configuration surface.

### Call site

The rule: a call site is a frame of your code, outside installed gems, Ruby,
this gem and whatever launched RSpec, shown as its real path relative to the
project root.

The project root is the nearest directory, from the launch directory up, that
holds `spec/` (where RSpec looks for the project), read once at load. It's never
the current directory, which the block may change or delete. Real paths make a
symlinked spec path and its target the same frame.

The callback resolves each frame of `caller` to its real path, then:

- cuts every frame outward of the outermost rspec-core frame: whatever launched
  the run (an app binstub, a gem's `bin/rspec`, `bundle exec`), wherever it's
  installed;
- cleans with one module-level `ActiveSupport::BacktraceCleaner.new`, which
  already silences gems on `Gem.path`, stdlib and `<internal:` frames, plus a
  silencer for this gem's own `lib/` (needed when it loads from a path) and one
  for RubyGems' `gems/<name>-<version>/` layout under any prefix (a standalone
  bundle isn't on `Gem.path`);
- strips the project root.

Frames outside the root stay absolute rather than being dropped: a path gem
beside the app is still your code. Silencing by what a frame is (a gem, the
launcher) fails loud, as an extra frame; keeping only what's under the root
would fail quiet, as a missing one.

Not `Rails.backtrace_cleaner`: it's `:nodoc:`, needs Rails, and silences `spec/`,
so a query issued straight from an example would get no call site.

## SQL analysis: a tokenizer, not pg_query

`RSpec::Query::SQL` exposes `tables`, `write_tables`, `operation`, `fingerprint`
and `strip_comments`, all built on one private tokenizer (StringScanner).

pg_query is a native extension that only parses Postgres. That's heavy for a
test helper, and it would leave sqlite and mysql on a second path. ActiveRecord's
SQL is regular enough for a tokenizer, and one covers all three adapters.

**Tokens** are quoted identifiers (`"x"`, `` `x` ``, and `[x]` where a name can
start), unquoted words, string literals (`'...'`, `E'...'`, postgres
dollar quotes), numbers, placeholders and punctuation. Comments are dropped, and
`strip_comments` exposes the same thing for pattern matching. Offsets are
bytes, so non-ASCII literals don't shift the token slices.

**Readings.** Dialects disagree on two lexing rules, so some SQL has more than
one plausible token stream:

- Block comments nest (postgres) unless nesting leaves a comment or quote open;
  then each ends at the first `*/` (sqlite, mysql).
- SQL containing a backslash is read twice: the default way (backslash escapes
  only after a backtick identifier) and with backslash escapes throughout. A
  reading that leaves a quote open is dropped, since no database runs it.
- When both readings close every quote, both count, erring toward reporting a
  table: `tables` and `write_tables` are their union.

`tables`, `write_tables` and `strip_comments` share these readings.
`strip_comments` drops only the comments every reading sees. `operation` and
`fingerprint` use the default reading.

**tables** walks the tokens with a paren stack. It reads a name after `FROM`,
`JOIN`, `INTO`, `UPDATE`, `TRUNCATE`, `TABLE` and DDL keywords, follows comma
lists, skips aliases, functions and expression parens (`EXTRACT(year FROM x)`),
and drops CTE names, which are scoped to their `WITH`. Schema-qualified names
are kept as written.

**write_tables** is the INSERT, UPDATE, DELETE and TRUNCATE targets, including
writes inside CTEs. Tables only read in a subquery or join aren't in it.

**operation** is the first keyword, or for `WITH ...` the first keyword after
the CTE list. TRUNCATE is `:delete`.

**fingerprint** turns literals and placeholders into `?`, collapses `IN (?, ?)`
lists and repeated `VALUES` groups, and squishes whitespace. That makes
`includes` and `insert_all` output stable across row counts.

**Accuracy bar.** Exact for everything Arel emits on sqlite, postgres and
mysql2/trilogy. Hand-written SQL is covered by the corpus specs and otherwise
best effort.

**Failure mode.** The tokenizer never raises; the worst case is `tables == []`.
Every failure lists each query with its tables, so a misread shows up as
`(no tables)` next to SQL a human can read.

## N+1 rule

Identical reads from the same call stack on the same database, two or more
times, within one request or job, are an N+1. `Queries#n_plus_ones` groups the
reads by `[fingerprint, call_stack, database, run]` and keeps every group of 2
or more.

- **The whole de-recursed stack, not the first frame.** Every loop iteration has
  the same stack, so the whole stack loses no detections and stops two callers
  of one shared helper from being lumped together. Dropping repeated lines
  (`backtrace.uniq`) puts each level of a recursion on one stack. Prosopite
  keys on the call stack for the same reason.
- **Reads only.** Writes in a loop are often deliberate.
- **No exemptions.** Batch iteration gets no special case: `find_each` over at
  least twice its batch size repeats its next-page query (`WHERE id > ?`) and is
  flagged. That's a loud fail, narrowed with `.on` or `.matching`. An exemption
  keyed on ActiveRecord's frames can't tell those pages from a per-record load
  that `&:association` or a `dependent:` callback runs inside the batch, and
  passes those silently.
- **Threshold 2, fixed.** Test data is small; no config until someone shows a
  false positive the stack key doesn't prevent.
- **Queries issued from the example count** (`2.times { User.find(1) }`),
  because spec frames are app frames.
- **One request or job at a time.** A server thread's stack has no spec frames,
  so a layout query on two page loads would share a stack. `run` keeps them
  apart: it's the active `ActiveSupport::Executor` run, which Rails starts per
  request (`ActionDispatch::Executor`) and per job (ActiveJob wraps `perform`
  in the reloader, which runs inside the executor). It's read from each
  executor subclass's `active_key` in `IsolatedExecutionState`, the same on AR
  7.1 through 8.1, and needs no Rails. A reloader run isn't a unit of its own,
  so `perform_now` inside a request stays in the request's run.
- **Outside a run, threads aren't kept apart.** Work fanned out over plain
  threads repeats one stack per thread, and that's an N+1. Keying on the
  thread would miss it, and wouldn't separate requests anyway: a server reuses
  its threads.

## Failure messages

A `description` sentence, then every captured query, with the ones behind the
failure marked `*`. The listing comes from `Formatter.list(queries, marked:)`:
each line shows the binds, the tables, and a `from` line with the `source`.
With several targets or `only_query`, a per-target summary comes first:

```
expected block to only query "users" exactly 1 time and "orders" exactly 2 times
  users: 1 (ok)
  orders: 3 (expected exactly 2 times)
  payments: 1 (not listed)
  ...listing, with the orders and payments queries marked...
```

In an app with more than one database, each line names its database after the
tables: `(audits @animals)`. A single-database app never sees it. A query from
another thread ends `(other thread)`.

N+1 groups show their cleaned backtrace. When the block made no queries, the
message ends `..., but no queries were made`. Listings aren't truncated: a
failure is exactly when you need them.

## Multiple databases

Queries are captured on every connection: `sql.active_record` is global, and
materialization covers every pool with a leased connection. Each query records
its `database`, the name of its pool's db config.

- **A model matches only its own database.** Its databases are every pool its
  `connection_specification_name` has, across roles and shards, so a replica
  read or a shard's query still matches the model, while a same-named table in
  another database doesn't. A table name or Symbol matches any database.
- **N+1 groups are per database**, so one loop over two databases isn't one.
- **The listing names each query's database in an app with more than one**
  (more than one db config name across its pools). Naming it only when a block
  spans databases would hide it when a model target misses because the block's
  one query ran on the other database. Naming it always would add `@primary` to
  every line of every single-database app.
- **No role or shard field.** Under transactional fixtures, the default in
  rspec-rails, the test setup points every role at the writer's pool, so a
  replica read runs on the writer and reports its role and database. The role
  the code asked for lives on whichever class called `connected_to`, which the
  payload doesn't say. A role field would read `:writing` for replica reads in
  the default setup. Shards keep their own pools under fixtures, so `database`
  already tells them apart.

## Tests

- **`spec/sql_spec.rb`** is a string corpus with no database: SQL in sqlite,
  postgres and mysql styles, with the expected `tables`, `write_tables`,
  `operation` and `fingerprint`.
- **Core and matchers** run on sqlite `:memory:` (`spec/support/database.rb`),
  with one group inside a transaction to exercise materialization.
- **`spec/capybara_spec.rb`** stands in for Capybara's include order in feature
  and system groups.
- **`spec/adapters_spec.rb`** runs real AR operations through `capture_queries`
  on sqlite, and on postgres or mysql when `DATABASE_URL` is set. It earns its
  place: correct tables on real adapter output is the gem's central claim.
- **CI** runs Ruby 3.3 through 4.0 on AR 8.1, the `gemfiles/` for AR 7.1, 7.2
  and 8.0, and one job each for postgres and mysql.

## File layout

```
lib/rspec-query.rb                  require "rspec/query"
lib/rspec/query.rb                  requires; ignore, capture, table_name, same_table?; ignore scope hooks
lib/rspec/query/sql.rb              SQL.tables / write_tables / operation / fingerprint / elide_insert / strip_comments
lib/rspec/query/query.rb            Query (Data.define), from_payload
lib/rspec/query/queries.rb          Queries collection, n_plus_ones
lib/rspec/query/capture.rb          subscription, ignore filter, cleaner, materialize
lib/rspec/query/table_names.rb      refuses table typos and SQL given as a table name
lib/rspec/query/formatter.rb        failure listing
lib/rspec/query/query_matcher.rb    query / make_queries / only_query / write_to_database
lib/rspec/query/n_plus_one_matcher.rb
lib/rspec/query/snapshot_matcher.rb match_query_snapshot: file path, claims, diff
lib/rspec/query/matchers.rb         RSpec::Matchers DSL methods, capture_queries, CapybaraQuery
```

Three matcher classes and no base class. They share the block protocol and a few
`QueryMatcher` class methods (`key`, `hit?`, `require_block!`), which is cheaper
than an abstraction. `QueryMatcher` holds the target grammar, counts,
exclusivity and the write scope: the gem's essential surface, in one file.
