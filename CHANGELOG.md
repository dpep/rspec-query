## Unreleased
- `match_query_snapshot` records a block's queries, values stripped, one per line, to `spec/query_snapshots/<spec path>/<example>.txt`, and fails with a diff when one is added, removed, changed or reordered. Commit the snapshot files; the run announces each one it writes. Rerun with `UPDATE_QUERY_SNAPSHOTS=1` to accept a change. A missing snapshot is written locally but fails when `CI` is set, so commit new snapshots before pushing. An INSERT's columns are left out, so adding a column to a table doesn't fail its snapshots. Name each snapshot when an example takes more than one, or when its description is too long for a file name: `match_query_snapshot("refund")`
- a mistyped table raises instead of passing under `not_to`: `not_to query(:order)` says `there's no "order" table; did you mean :orders?`. It covers every matcher, chain and hash key that takes a table, and `Queries#touching`. **A spec that passed only because of a typo now raises**: fix the name, then check the spec still passes, since it wasn't testing anything before. To target a table that doesn't exist and is this close to one that does, use a Regexp, as in `query(/\border\b/)`. Names close to no table, and schema-qualified names, are still allowed
- a String that can't be a table name (`"INSERT INTO"`, `"COUNT(*)"`, `"DELETE"`) raises as a target: use a Regexp or `.matching`
- `exactly`, `at_least` and `at_most` take `:once`, `:twice` and `:thrice`, and `thrice` and `time` are chains, as in rspec-mocks: `query(:orders).at_least(:once)`, `query.exactly(1).time`
- when `to cause_n_plus_one` fails because no query repeated, the message says the pin can go if the N+1 is fixed

## 0.2.0 (2026-12-20)
- a model target matches only queries on its own database, in any role or shard; a table name matches any database. A spec that passed on a same-named table in another database fails: target the table name, or the model that owns the table
- `cause_n_plus_one` counts repeats within one database and one request or job (one Rails executor run). A `to cause_n_plus_one` that pinned the same read on two databases, or a once-per-page query across page loads, fails: neither is an N+1, so remove the pin
- `cause_n_plus_one.except(*targets)`: the mirror of `.on`, leaving out N+1s that touch the given tables or models or match the given patterns, so `not_to cause_n_plus_one.except(:comments)` allow-lists a known N+1 and guards the rest. Combines with `.on` and `.matching`
- `between` count chain, taking a Range or two Integers, as in `query.between(2..3).times`: a range of queries, with or without a target, with the full listing on failure
- each query records its `database` (the database config name), `thread`, and `run` (an id for the Rails executor run, one request or job, it was made in)
- in an app with more than one database, the failure listing names each query's, as in `(audits @animals)`, and it marks a query from a thread other than the example's `(other thread)`, such as a Capybara server's or a job an earlier example left running
- chaining two counts that form a range suggests the `between` that says so
- call sites are real paths relative to the project root (the nearest directory holding `spec/`). The same line gives the same call site across `Dir.chdir` in the block, from a subdirectory launch and through a symlinked spec path, and a deleted working directory doesn't raise
- frames outward of RSpec's runner (an app's `bin/rspec` binstub, a `--user-install` gem bin, a symlinked `BUNDLE_PATH`) are dropped
- gem frames from a `bundle install --standalone` bundle are dropped
- the gem ships the `docs/` guides, and its page has a real summary and links to the docs and the issue tracker

## 0.1.0 (2026-12-20)
- initial release
- `query(*targets)` (and `make_queries`, for groups that shadow `query`): assert a block queries the database, given tables, models, Regexps on the SQL, or a hash of per-target counts (Integer or Range). Is the matcher wherever `query` would be Capybara's (feature and system specs, or any group including `Capybara::DSL`); a user's own `query` helper, `let` or `def` wins
- targets match schema-qualified table names by their last part; abstract classes and STI subclasses are refused, since their queries can't be told apart
- `only_query(*targets)`: like `query`, and fails if any query touches an unlisted table. A table-less SELECT is allowed; other table-less statements are unlisted
- `write_to_database(*targets)`: like `query`, counting only the statements that write each table (a table read in a subquery or join doesn't count)
- count chains (`once`, `twice`, `exactly`, `at_least`, `at_most`, `times`) and `.matching(pattern)` to narrow by SQL, each used at most once
- `cause_n_plus_one`: repeated reads from the same call stack, recursion included, narrowed with `.on(*targets)` and `.matching(pattern)`
- `capture_queries { }` returns the block's queries for custom assertions, with `tables`, `reads`, `writes`, `touching`, `matching`, `select`/`filter`/`reject`, `last` and `n_plus_ones`
- failure messages list every query with its binds, tables and call site, marking the ones that caused the failure
- table detection handles joins, subqueries, CTEs, comma joins, schema-qualified names, DDL, TRUNCATE (as a delete), query-log comments, non-ASCII literals, postgres dollar quotes, and UPDATE..FROM / DELETE..USING on sqlite, postgres and mysql
- patterns ignore SQL comments, so query-log tags can't satisfy them
- schema, transaction and query-cache noise is ignored by default (`RSpec::Query.ignore`), and changes to the list last for the example, group or suite that made them
- depends on activerecord, rspec-core and rspec-expectations; supports ActiveRecord 7.1 through 8.1 on Ruby 3.3 and later
