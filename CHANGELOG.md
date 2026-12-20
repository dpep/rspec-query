## Unreleased
<!-- lane: databases-threads -->
- each query records its `database` (the db config name). A model target matches only queries on its own database, in any role or shard, so a same-named table in another database no longer satisfies it; a table name still matches any database. The same read on two databases is no longer an N+1, and in an app with more than one database the listing names each query's: `(audits @animals)`
- each query records its `thread`, and the listing marks queries from a thread other than the example's `(other thread)`, such as a Capybara server's or a job left running by an earlier example
- an N+1 is counted within one request or job (one Rails executor run, recorded as `run`), so a once-per-page query on two page loads from a server thread is no longer an N+1; an N+1 inside one page is still caught
- `between` count chain, taking a Range or two Integers, as in `query.between(2..3).times`: a range of queries with or without a target, with the full listing on failure. Chaining two counts that form a range now suggests it
<!-- lane: frames -->
- call sites are real paths relative to the project root (the nearest directory holding `spec/`), read once at load. The same line gives the same call site across `Dir.chdir` in the block, from a subdirectory launch and through a symlinked spec path, and a deleted working directory doesn't raise
- frames outward of RSpec's runner (an app's `bin/rspec` binstub, a `--user-install` gem bin, a symlinked `BUNDLE_PATH`) are dropped
- gem frames from a `bundle install --standalone` bundle are dropped
<!-- lane: n-plus-one-except -->
- `cause_n_plus_one.except(*targets)`: the mirror of `.on`, leaving out N+1s that touch the given tables or models or match the given patterns, so `not_to cause_n_plus_one.except(:comments)` allow-lists a known N+1 and guards the rest. Combines with `.on` and `.matching`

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
