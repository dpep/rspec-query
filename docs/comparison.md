# Compared with other libraries

[README](../README.md) · [query](query.md) · [cause_n_plus_one](n-plus-one.md) · [capture_queries](capture-queries.md) · [comparison](comparison.md)

rspec-query builds on a lot of good work. Features below are as each project's
README describes them, as of 2026-12; a dash means the README doesn't offer it.

| | framework | counts | tables or models | SQL pattern | writes | N+1 |
|---|---|---|---|---|---|---|
| rspec-query | RSpec | exact, range | yes | yes | yes | same call stack |
| [db-query-matchers](https://github.com/sds/db-query-matchers) | RSpec | exact, range | – | yes | yes | – |
| [rspec-sqlimit](https://github.com/nepalez/rspec-sqlimit) | RSpec | upper bound | – | yes | – | – |
| [rspec-activerecord-expectations](https://github.com/jmmastey/rspec-activerecord-expectations) | RSpec | bounds; by query type | – | – | by query type | repeated loads of a model |
| [rspec-sql](https://github.com/openfoodfoundation/rspec-sql) | RSpec | by operation and table | yes | – | by operation | – |
| [Rails QueryAssertions](https://api.rubyonrails.org/classes/ActiveRecord/Assertions/QueryAssertions.html) | Minitest | exact, or at least one | – | yes | – | – |
| [n_plus_one_control](https://github.com/palkan/n_plus_one_control) | both | constant or linear growth | – | yes | – | scaling runs |
| [Prosopite](https://github.com/charkost/prosopite) | both | – | – | – | – | same call stack |
| [Bullet](https://github.com/flyerhzm/bullet) | both | – | – | – | – | eager-loading analysis |

- **db-query-matchers** counts a block's queries with
  `make_database_queries(count: 1..3)`, filters them with `matching:`, and picks
  out writes with `manipulative:`. `make_queries` echoes its name.
- **rspec-sqlimit** prints every query on failure and, with a `with:` filter,
  marks the ones that counted. rspec-query's failure listing is that idea.
- **rspec-activerecord-expectations** counts by query type and has transaction
  matchers (`commit_a_transaction`), which rspec-query doesn't. Its
  `repeatedly_load` catches N+1s by model.
- **rspec-sql** asserts a summary of queries by operation and table, the closest
  idea to table targets. It's AGPL-licensed; rspec-query is MIT.
- **Rails' QueryAssertions** (`assert_queries_count`, `assert_queries_match`,
  Rails 7.2 and later) cover the basics with nothing to install. On Minitest,
  use them. rspec-query materializes pending transactions before the block the
  same way they do.
- **n_plus_one_control** runs a block at several data sizes and checks the query
  count stays flat. That catches N+1s a single run can miss, and it's the better
  tool when data volume is the question.
- **Prosopite** finds N+1s as the same query fingerprint from the same call
  stack; `cause_n_plus_one` uses that rule. It also has an RSpec matcher
  (`have_n_plus_one_queries`), hooks to scan every test, allow lists and a todo
  file, so reach for it to guard a whole suite.
- **Bullet** watches requests in development and tests, and also flags unused
  eager loading and missing counter caches, which rspec-query doesn't look for.
