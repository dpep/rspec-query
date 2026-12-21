# Compared with other libraries

[README](../README.md) · [query](query.md) · [cause_n_plus_one](n-plus-one.md) · [snapshots](snapshots.md) · [capture_queries](capture-queries.md) · [comparison](comparison.md)

rspec-query builds on a lot of good work. Features below are as each project's
README describes them, as of 2026-12; a dash means the README doesn't offer it.

| | framework | counts | tables or models | SQL pattern | writes | N+1 |
|---|---|---|---|---|---|---|
| rspec-query | RSpec | exact, range | yes | yes | yes | same call stack |
| [db-query-matchers](https://github.com/sds/db-query-matchers) | RSpec | exact, range | – | yes | yes | – |
| [rspec-sqlimit](https://github.com/nepalez/rspec-sqlimit) | RSpec | upper or lower bound | – | yes | – | – |
| [rspec-activerecord-expectations](https://github.com/jmmastey/rspec-activerecord-expectations) | RSpec | bounds; by query type | – | – | by query type | repeated loads of a model |
| [rspec-sql](https://github.com/openfoodfoundation/rspec-sql) | RSpec | by operation and table | yes | – | by operation | – |
| [Rails QueryAssertions](https://api.rubyonrails.org/classes/ActiveRecord/Assertions/QueryAssertions.html) | Minitest | exact, or at least one | – | yes | – | – |
| [n_plus_one_control](https://github.com/palkan/n_plus_one_control) | both | constant or linear growth | – | yes | – | scaling runs |
| [Prosopite](https://github.com/charkost/prosopite) | both | – | – | – | – | same call stack |
| [Bullet](https://github.com/flyerhzm/bullet) | both | – | – | – | – | eager-loading analysis |

- **db-query-matchers** counts queries with `make_database_queries(count: 1..3)`,
  filters them with `matching:`, and picks out writes with `manipulative:`.
  [`make_queries`](query.md#make_queries) borrows its name.
- **rspec-sqlimit** prints every query on failure and marks the ones its `with:`
  filter counted. rspec-query's failure listing does the same.
- **rspec-activerecord-expectations** counts by query type, catches N+1s by
  model with `repeatedly_load`, and has transaction matchers
  (`commit_a_transaction`), which rspec-query doesn't.
- **rspec-sql** asserts a summary of queries by operation and table, the closest
  thing to table targets. It's AGPL; rspec-query is MIT.
- **Rails' QueryAssertions** (`assert_queries_count`, `assert_queries_match`,
  Rails 7.2+) cover the basics with nothing to install. On Minitest, use them.
  Like them, rspec-query materializes pending transactions before the block.
- **n_plus_one_control** runs a block at several data sizes and checks the query
  count stays flat. It catches N+1s a single run can miss, so reach for it when
  data volume is the question.
- **Prosopite** flags the same fingerprint from the same call stack, the rule
  `cause_n_plus_one` uses. It adds an RSpec matcher (`have_n_plus_one_queries`),
  hooks to scan every test, allow lists and a todo file, so reach for it to
  guard a whole suite.
- **Bullet** watches requests in development and tests, and also flags unused
  eager loading and missing counter caches, which rspec-query doesn't.


## Migrating

Most specs port line for line:

| from | to |
|---|---|
| db-query-matchers `make_database_queries(count: 3)` | `query.exactly(3).times` |
| db-query-matchers `make_database_queries(count: 2..3)` | `query.between(2..3).times` |
| db-query-matchers `matching: /orders/, count: 2` | `query.matching(/orders/).twice`, or `query(:orders).twice` |
| db-query-matchers `manipulative: true` | `write_to_database` |
| db-query-matchers `manipulative: true, matching: /payments/` | `write_to_database.matching(/payments/)`, or `write_to_database(:payments)` |
| db-query-matchers `ignores` | `RSpec::Query.ignore << /pattern/` |
| rspec-sqlimit `not_to exceed_query_limit(n)` | `query.at_most(n).times` |
| rspec-sqlimit `to exceed_query_limit(n)` | `query.at_least(n + 1).times` |
| rspec-sqlimit `.with(/INSERT/)` | `.matching(/INSERT/)` |
| Prosopite `have_n_plus_one_queries` | `cause_n_plus_one` |
| Prosopite `ignore_queries` | `cause_n_plus_one.except(/pattern/)`, or `.except(:table)` |

Counts can still change, because the libraries count different things by
default:

| statement | rspec-query | db-query-matchers | rspec-sqlimit |
|---|---|---|---|
| schema lookups | ignored | counted, unless `schemaless` | ignored |
| BEGIN, COMMIT and savepoints | ignored | counted | counted |
| query-cache hits | ignored | counted, unless `ignore_cached` | ignored |

So a ported exact count often needs lowering, and a ported `at_most` allows
more real queries than before. [Ignored queries](../README.md#ignored-queries)
shows how to count any of these.

db-query-matchers counts a query that's a write *or* matches `matching:`, so
`manipulative: true, matching: /payments/` counts every write. Its port counts
only writes that match, and fails if the original only passed because of that.

There's no form for Prosopite's `allow_stack_paths`, which allows N+1s by call
site, or for db-query-matchers' `database_role:`. That option checks the role
the code asked for, while rspec-query records the database a query ran on, and
under transactional tests Rails runs every role on the writer's connection. So
`database` can't tell replica reads apart there. Outside transactional tests it
names the replica's config, which a
[`capture_queries`](capture-queries.md) assertion can check.
