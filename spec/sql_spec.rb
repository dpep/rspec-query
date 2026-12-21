# Corpus of [sql, tables, operation]. Unless marked hand-written, each SQL
# string is real ActiveRecord 8.1 output on sqlite ("x", ?), postgres ("x", $1)
# or mysql2 (`x`, inlined literals).
RSpec.describe RSpec::Query::SQL do
  def self.corpus(kind, cases)
    context kind do
      cases.each do |sql, tables, operation|
        it sql do
          expect(described_class.tables(sql)).to eq tables
          expect(described_class.operation(sql)).to eq operation
        end
      end
    end
  end

  corpus "where, find, exists?, count, pluck", [
    ['SELECT "users".* FROM "users" WHERE "users"."name" = ?', %w[users], :select],
    ['SELECT "users".* FROM "users" WHERE "users"."id" = $1 LIMIT $2', %w[users], :select],
    ["SELECT `users`.* FROM `users` WHERE `users`.`name` = 'a'", %w[users], :select],
    ['SELECT 1 AS one FROM "users" WHERE "users"."name" = ? LIMIT ?', %w[users], :select],
    ['SELECT COUNT(*) FROM "users"', %w[users], :select],
    ['SELECT COUNT(*) FROM (SELECT 1 AS one FROM "users" LIMIT ?) AS subquery_for_count', %w[users], :select],
    ["SELECT COUNT(*) FROM (SELECT 1 AS one FROM `users` LIMIT 5) subquery_for_count", %w[users], :select],
    ['SELECT COUNT(*) AS "count_all", "posts"."user_id" AS "posts_user_id" FROM "posts" GROUP BY "posts"."user_id"', %w[posts], :select],
    ['SELECT SUM("orders"."total") AS "sum_total", "orders"."user_id" AS "orders_user_id" FROM "orders" GROUP BY "orders"."user_id" HAVING (SUM(total) > $1)', %w[orders], :select],
    ['SELECT DISTINCT "orders"."user_id" FROM "orders"', %w[orders], :select],
    ['SELECT "users".* FROM "users" WHERE ("users"."name" = ? OR "users"."name" = ?)', %w[users], :select],
    ['SELECT "users".* FROM "users" WHERE "users"."name" = $1 FOR UPDATE', %w[users], :select],
    ['SELECT "users".* FROM "users" ORDER BY "users"."id" ASC LIMIT $1 OFFSET $2', %w[users], :select],
  ]

  corpus "joins, includes, eager_load", [
    ['SELECT "posts".* FROM "posts" INNER JOIN "users" ON "users"."id" = "posts"."user_id" WHERE "users"."name" = ?', %w[posts users], :select],
    ['SELECT "users".* FROM "users" INNER JOIN "posts" ON "posts"."user_id" = "users"."id" INNER JOIN "comments" ON "comments"."post_id" = "posts"."id"', %w[users posts comments], :select],
    ['SELECT "users".* FROM "users" LEFT OUTER JOIN "orders" ON "orders"."user_id" = "users"."id" WHERE "orders"."id" IS NULL', %w[users orders], :select],
    ['SELECT "payments".* FROM "payments" INNER JOIN "orders" ON "payments"."order_id" = "orders"."id" WHERE "orders"."user_id" = $1', %w[payments orders], :select],
    ['SELECT "posts".* FROM "posts" WHERE "posts"."user_id" IN ($1, $2)', %w[posts], :select],
    ['SELECT "users"."id" AS t0_r0, "users"."name" AS t0_r1, "posts"."id" AS t1_r0, "posts"."user_id" AS t1_r1, "posts"."title" AS t1_r2 FROM "users" LEFT OUTER JOIN "posts" ON "posts"."user_id" = "users"."id" WHERE "posts"."title" = ?', %w[users posts], :select],
    ['SELECT COUNT(DISTINCT "users"."id") FROM "users" INNER JOIN "posts" ON "posts"."user_id" = "users"."id"', %w[users posts], :select],
    ['SELECT "users"."name", "orders"."total" FROM "users" INNER JOIN "orders" ON "orders"."user_id" = "users"."id"', %w[users orders], :select],
    ["SELECT 1 AS one FROM `users` INNER JOIN `orders` ON `orders`.`user_id` = `users`.`id` WHERE `orders`.`total` = 1 LIMIT 1", %w[users orders], :select],
    # hand-written
    ["select u.* from users u join orders o on o.user_id = u.id", %w[users orders], :select],
    ['SELECT * FROM "posts" INNER JOIN "comments" USING ("post_id")', %w[posts comments], :select],
    ["SELECT * FROM (users JOIN orders ON orders.user_id = users.id)", %w[users orders], :select],
    ["SELECT * FROM users NATURAL JOIN orders CROSS JOIN payments", %w[users orders payments], :select],
  ]

  corpus "subqueries", [
    ['SELECT "posts".* FROM "posts" WHERE "posts"."user_id" IN (SELECT "users"."id" FROM "users" WHERE "users"."name" = ?)', %w[posts users], :select],
    ['SELECT "users".* FROM "users" WHERE "users"."id" NOT IN (SELECT "orders"."user_id" FROM "orders")', %w[users orders], :select],
    ['SELECT "users".* FROM "users" WHERE EXISTS (SELECT "orders".* FROM "orders" WHERE (orders.user_id = users.id))', %w[users orders], :select],
    ['SELECT "users".* FROM (SELECT "users".* FROM "users" WHERE "users"."name" = $1) users', %w[users], :select],
    ['SELECT "users".* FROM (SELECT "users".* FROM "users" WHERE "users"."name" = ?) AS users', %w[users], :select],
    # hand-written
    ["SELECT COALESCE((SELECT MAX(id) FROM orders), 0) FROM users", %w[orders users], :select],
    ["SELECT * FROM (SELECT * FROM users) u, orders o WHERE o.user_id = u.id", %w[users orders], :select],
    ["SELECT * FROM users, LATERAL (SELECT * FROM orders WHERE orders.user_id = users.id LIMIT 1) o", %w[users orders], :select],
    ["(SELECT id FROM users) UNION (SELECT id FROM admins)", %w[users admins], :select],
    ["SELECT id FROM users UNION ALL SELECT user_id FROM orders", %w[users orders], :select],
  ]

  corpus "comma joins and aliases (hand-written, as in from/find_by_sql)", [
    ["SELECT x.* FROM users x, orders o WHERE (o.user_id = x.id)", %w[users orders], :select],
    ["SELECT u.* FROM users AS u, posts AS p, comments c WHERE p.user_id = u.id", %w[users posts comments], :select],
    ['SELECT * FROM "users" "u", "orders" "o"', %w[users orders], :select],
  ]

  corpus "CTEs", [
    ['WITH "recent" AS (SELECT "posts".* FROM "posts" WHERE "posts"."title" = ?) SELECT "posts".* FROM "posts" JOIN recent ON recent.id = posts.id', %w[posts], :select],
    ['WITH "recent" AS (SELECT "posts".* FROM "posts" WHERE "posts"."title" = $1) SELECT "posts".* FROM recent AS posts', %w[posts], :select],
    ['WITH "a" AS (SELECT "users".* FROM "users" WHERE "users"."name" = ?), "b" AS (SELECT "posts".* FROM "posts" WHERE "posts"."title" = ?) SELECT "users".* FROM "users" JOIN a ON a.id = users.id JOIN b ON b.user_id = users.id', %w[users posts], :select],
    ['WITH RECURSIVE "tree" AS ( SELECT "posts".* FROM "posts" WHERE "posts"."id" = 1 UNION ALL SELECT "posts".* FROM "posts" JOIN tree ON tree.id = posts.user_id ) SELECT "posts".* FROM tree AS posts', %w[posts], :select],
    ["WITH RECURSIVE `tree` AS ( SELECT `posts`.* FROM `posts` WHERE `posts`.`id` = 1 UNION ALL SELECT `posts`.* FROM `posts` JOIN tree ON tree.id = posts.user_id ) SELECT `posts`.* FROM tree AS posts", %w[posts], :select],
    # hand-written
    ['WITH "posts" AS (SELECT * FROM "posts" WHERE "title" = ?) SELECT * FROM posts', %w[posts], :select],
    ["WITH t(n) AS (VALUES (1), (2)) SELECT * FROM t", [], :select],
    ["WITH x AS MATERIALIZED (SELECT * FROM orders) SELECT * FROM x JOIN users ON users.id = x.user_id", %w[orders users], :select],
    ["WITH d AS (DELETE FROM orders RETURNING *) INSERT INTO archived_orders SELECT * FROM d", %w[orders archived_orders], :insert],
    ["WITH s AS (SELECT id FROM users) UPDATE orders SET total = 0 WHERE user_id IN (SELECT id FROM s)", %w[users orders], :update],
    ["WITH s AS (SELECT id FROM users) DELETE FROM orders WHERE user_id IN (SELECT id FROM s)", %w[users orders], :delete],
    ['SELECT "orders".* FROM "orders" WHERE "orders"."user_id" IN (WITH "payments" AS (SELECT "orders"."id", "orders"."user_id" FROM "orders") SELECT "users"."id" FROM payments AS users) AND "orders"."id" IN (SELECT "payments"."order_id" FROM "payments")', %w[orders payments], :select],
    # hand-written: a CTE name is visible only inside its WITH's statement
    ["SELECT * FROM (WITH orders AS (SELECT 1) SELECT * FROM orders) a, orders", %w[orders], :select],
    ["WITH a AS (WITH b AS (SELECT 1) SELECT * FROM b) SELECT * FROM a, b", %w[b], :select],
    ["WITH x AS (SELECT 1) SELECT * FROM x; SELECT * FROM x", %w[x], :select],
    ["WITH o AS (SELECT * FROM orders) SELECT * FROM o, (SELECT * FROM o) z", %w[orders], :select],
    ["WITH a AS (SELECT * FROM users), b AS (SELECT * FROM a) SELECT * FROM b", %w[users], :select],
    ["WITH RECURSIVE t AS (SELECT 1 AS id UNION ALL SELECT id + 1 FROM t WHERE id < 3) SELECT * FROM t, (SELECT * FROM users) u", %w[users], :select],
    # a CTE can't be a write target: these write the real table
    ["WITH tags AS (SELECT 1) INSERT INTO tags (name) VALUES ('a')", %w[tags], :insert],
    ["WITH users AS (SELECT * FROM orders) UPDATE users SET name = 'x'", %w[orders users], :update],
    ["WITH payments AS (SELECT 1) DELETE FROM payments", %w[payments], :delete],
  ]

  corpus "schema-qualified and quoted names", [
    ['SELECT "public"."users".* FROM "public"."users" WHERE "public"."users"."name" = \'a\'', %w[public.users], :select],
    ["SELECT `public`.`users`.* FROM `public`.`users` WHERE `public`.`users`.`name` = 'a'", %w[public.users], :select],
    # hand-written
    ["SELECT * FROM analytics.events e JOIN public.users u ON u.id = e.user_id", %w[analytics.events public.users], :select],
    ['SELECT * FROM "order items" JOIN "select" ON true', ["order items", "select"], :select],
    ['SELECT * FROM "we""ird"', ['we"ird'], :select],
    ["SELECT * FROM [users] JOIN [dbo].[orders] ON 1 = 1", %w[users dbo.orders], :select],
    ["SELECT [id], (SELECT COUNT(*) FROM payments) FROM [users]", %w[payments users], :select],
    ["CREATE TABLE [x] ([id] int REFERENCES [users])", %w[x users], :other],
    # postgres arrays and subscripts aren't [names]
    ["SELECT ARRAY[users.id, (SELECT MAX(id) FROM orders)] FROM users", %w[orders users], :select],
    ["SELECT ARRAY[id, user_id] FROM orders", %w[orders], :select],
    ["SELECT (ARRAY[1, 2])[(SELECT 1 FROM orders LIMIT 1)] FROM users", %w[orders users], :select],
    ["SELECT tags[1], tags[i] FROM posts", %w[posts], :select],
  ]

  corpus "comments and query-log tags", [
    ['SELECT "users".* FROM "users" WHERE "users"."name" = ? /*custom:FROM orders*/', %w[users], :select],
    ['SELECT "users".* FROM "users" /* from posts */', %w[users], :select],
    ['SELECT /*+ MAX_EXECUTION_TIME(50) */ "users".* FROM "users"', %w[users], :select],
    # hand-written
    ["/*application:App,controller:orders*/ SELECT * FROM users", %w[users], :select],
    ["SELECT * FROM users -- JOIN orders\nWHERE id = 1", %w[users], :select],
    ["SELECT * FROM users /* unterminated FROM orders", %w[users], :select],
    # postgres nests block comments; sqlite and mysql end them at the first */
    ["SELECT /* a /* b */ FROM orders */ * FROM users", %w[users], :select],
    ["SELECT /* a /* b */ * FROM users JOIN orders ON 1 = 1", %w[users orders], :select],
    ["/* x /* y */ SELECT * FROM users /* z */ JOIN orders ON 1 = 1", %w[users orders], :select],
    # nesting that closes at a */ inside a later quote leaves that quote open
    ["SELECT /* see /* note */ id FROM payments WHERE 'x' <> '*/'", %w[payments], :select],
    ['SELECT /* see /* note */ id FROM payments WHERE "*/" = 1', %w[payments], :select],
    ["SELECT /* see /* note */ id FROM payments WHERE x = $q$*/$q$", %w[payments], :select],
    ["SELECT /* a /* b */ c */ id FROM payments WHERE 'x' <> '*/'", %w[payments], :select],
  ]

  corpus "string literals", [
    ["SELECT `users`.* FROM `users` WHERE `users`.`name` = 'it\\'s \\\\ x'", %w[users], :select],
    # hand-written
    ["SELECT * FROM users WHERE name = 'x FROM orders'", %w[users], :select],
    ["SELECT * FROM users WHERE name = 'it''s FROM orders' AND id IN (SELECT user_id FROM payments)", %w[users payments], :select],
    ["SELECT * FROM users WHERE name = E'it\\'s FROM orders' AND id IN (SELECT user_id FROM payments)", %w[users payments], :select],
    ["SELECT * FROM `users` WHERE name = 'it\\'s FROM orders' AND id IN (SELECT user_id FROM payments)", %w[users payments], :select],
    ["SELECT * FROM users WHERE path = 'C:\\' AND id IN (SELECT user_id FROM payments)", %w[users payments], :select],
    ["SELECT * FROM users WHERE name = 'café' AND id IN (SELECT user_id FROM payments)", %w[users payments], :select],
    # postgres dollar quoting
    ["SELECT $tag$ ' $tag$ FROM orders", %w[orders], :select],
    ["SELECT $$ FROM orders $$ AS x FROM users", %w[users], :select],
    ["SELECT * FROM users WHERE name = $q$it's FROM $$ orders$q$ AND id IN (SELECT 1 FROM payments)", %w[users payments], :select],
    ["SELECT * FROM users WHERE id = $id AND name = $name", %w[users], :select],
    # sqlite and postgres with prepared_statements: false; a backtick in a literal
    ['SELECT "users".* FROM "users" WHERE ("users"."name" = \'`\' OR "users"."name" = \'C:\\\') AND "users"."id" IN (SELECT "orders"."user_id" FROM "orders")', %w[users orders], :select],
    ["SELECT `users`.* FROM `users` WHERE `users`.`bio` = 'it\\'s from paris' AND `users`.`id` = 1", %w[users], :select],
    # mysql find_by_sql with a sanitized literal, no backticks
    ["SELECT * FROM users WHERE name = 'it\\'s' AND id IN (SELECT user_id FROM payments)", %w[users payments], :select],
    # read both ways; a reading that leaves a quote open is dropped
    ["SELECT * FROM users WHERE path = 'C:\\' AND name = 'x FROM orders'", %w[users], :select],
    ["SELECT * FROM users WHERE name LIKE 'a!%' ESCAPE '\\' AND name <> 'sent from my phone'", %w[users], :select],
    ["SELECT * FROM users WHERE a = 'x\\'' AND id IN (SELECT 1 FROM payments) AND b = 'y\\''", %w[users payments], :select],
    ['SELECT "é", x FROM "naïve" JOIN orders ON true', %w[naïve orders], :select],
  ]

  corpus "FROM that isn't a table (hand-written)", [
    ['SELECT "orders".* FROM "orders" WHERE (EXTRACT(year FROM CURRENT_DATE) > $1)', %w[orders], :select],
    ["SELECT EXTRACT(EPOCH FROM created_at) FROM orders", %w[orders], :select],
    ["SELECT * FROM users WHERE name IS DISTINCT FROM 'x'", %w[users], :select],
    ["SELECT * FROM users WHERE name IS NOT DISTINCT FROM nickname", %w[users], :select],
    ["SELECT TRIM(BOTH ' ' FROM name), SUBSTRING(name FROM 1 FOR 3) FROM users", %w[users], :select],
    ["SELECT CAST(total AS text) FROM orders", %w[orders], :select],
  ]

  corpus "functions in FROM (hand-written)", [
    ["SELECT * FROM generate_series(1, 3) AS g(n), users", %w[users], :select],
    ["SELECT * FROM unnest($1::int[]) AS u(id) JOIN users ON users.id = u.id", %w[users], :select],
    ["SELECT * FROM json_each('[1,2]') j JOIN orders ON orders.id = j.value", %w[orders], :select],
    ["SELECT * FROM (VALUES (1), (2)) AS v(id) JOIN users ON users.id = v.id", %w[users], :select],
  ]

  corpus "inserts", [
    ['INSERT INTO "users" ("name") VALUES (?) RETURNING "id"', %w[users], :insert],
    ["INSERT INTO `users` (`name`) VALUES ('c')", %w[users], :insert],
    ['INSERT INTO "comments" ("body","post_id") VALUES (\'c\', 1), (\'d\', 1) ON CONFLICT  DO NOTHING RETURNING "id"', %w[comments], :insert],
    ['INSERT INTO "orders" ("id","total","user_id") VALUES (1, 5, 1) ON CONFLICT ("id") DO UPDATE SET "total"=excluded."total","user_id"=excluded."user_id" RETURNING "id"', %w[orders], :insert],
    ["INSERT INTO `comments` (`body`,`post_id`) VALUES ('c', 1), ('d', 1) AS `comments_values` ON DUPLICATE KEY UPDATE `body`=`comments`.`body`", %w[comments], :insert],
    ["INSERT INTO `orders` (`id`,`total`,`user_id`) VALUES (1, 5, 1) AS `orders_values` ON DUPLICATE KEY UPDATE `id`=`orders_values`.`id`,`total`=`orders_values`.`total`,`user_id`=`orders_values`.`user_id`", %w[orders], :insert],
    ['INSERT INTO "posts" ("title","user_id") VALUES (\'C:\\\', 1), (\'it\'\'s\', 1) ON CONFLICT  DO NOTHING RETURNING "id"', %w[posts], :insert],
    ["INSERT INTO `posts` (`title`,`user_id`) VALUES ('C:\\\\', 1), ('it\\'s', 1) AS `posts_values` ON DUPLICATE KEY UPDATE `title`=`posts`.`title`", %w[posts], :insert],
    # hand-written
    ["INSERT INTO archived_orders (id, total) SELECT id, total FROM orders WHERE total = 0", %w[archived_orders orders], :insert],
    ["INSERT INTO users(name) VALUES ('a')", %w[users], :insert],
  ]

  corpus "updates", [
    ['UPDATE "orders" SET "total" = ? WHERE "orders"."user_id" = ?', %w[orders], :update],
    ["UPDATE `users` SET `users`.`name` = 'z' WHERE `users`.`id` = 1", %w[users], :update],
    ['UPDATE "orders" SET "total" = COALESCE("orders"."total", 0) + $1 WHERE "orders"."id" = $2', %w[orders], :update],
    ['UPDATE "posts" SET title = \'it\'\'s\' WHERE "posts"."id" = ?', %w[posts], :update],
    ['UPDATE "orders" AS "__active_record_update_alias" SET "total" = ? FROM "orders" INNER JOIN "users" ON "users"."id" = "orders"."user_id" WHERE "users"."name" = ? AND "orders"."id" = "__active_record_update_alias"."id"', %w[orders users], :update],
    ['UPDATE "orders" "__active_record_update_alias" SET "total" = $1 FROM "orders" INNER JOIN "users" ON "users"."id" = "orders"."user_id" WHERE "users"."name" = $2 AND "orders"."id" = "__active_record_update_alias"."id"', %w[orders users], :update],
    ["UPDATE `orders` INNER JOIN `users` ON `users`.`id` = `orders`.`user_id` SET `orders`.`total` = 8 WHERE `users`.`name` = 'a'", %w[orders users], :update],
    # hand-written
    ["UPDATE orders SET total = p.amount FROM payments p WHERE p.order_id = orders.id", %w[orders payments], :update],
    ["UPDATE orders o, users u SET o.total = 0 WHERE o.user_id = u.id", %w[orders users], :update],
    ["UPDATE OR IGNORE orders SET total = 1", %w[orders], :update],
    ["UPDATE (orders JOIN users ON users.id = orders.user_id) SET orders.total = 0", %w[orders users], :update],
  ]

  corpus "deletes", [
    ['DELETE FROM "payments" WHERE "payments"."amount" = ?', %w[payments], :delete],
    ['DELETE FROM "payments" WHERE ("payments"."id") IN (SELECT "payments"."id" FROM "payments" INNER JOIN "orders" ON "orders"."id" = "payments"."order_id" WHERE "orders"."total" = ?)', %w[payments orders], :delete],
    ["DELETE `payments` FROM `payments` INNER JOIN `orders` ON `orders`.`id` = `payments`.`order_id` WHERE `orders`.`total` = 0", %w[payments orders], :delete],
    ['DELETE FROM "users" WHERE "users"."id" > $1 AND "users"."id" <= $2', %w[users], :delete],
    # hand-written
    ["DELETE FROM payments USING orders WHERE orders.id = payments.order_id", %w[payments orders], :delete],
    ["DELETE FROM ONLY payments WHERE amount = 0", %w[payments], :delete],
  ]

  corpus "truncate", [
    ['TRUNCATE TABLE "tags"', %w[tags], :delete],
    ["TRUNCATE TABLE `tags`", %w[tags], :delete],
    # hand-written
    ["TRUNCATE tags, comments", %w[tags comments], :delete],
  ]

  corpus "DDL", [
    ['CREATE TABLE "tmp_a" ("id" bigserial primary key, "x" character varying)', %w[tmp_a], :other],
    ['CREATE TABLE "tmp_c" ("id" bigint NOT NULL, "user_id" bigint, CONSTRAINT "fk_rails_1" FOREIGN KEY ("user_id") REFERENCES "users" ("id") ON DELETE CASCADE, "name" text)', %w[tmp_c users], :other],
    ['ALTER TABLE "users" ADD "zz" integer', %w[users], :other],
    ['ALTER TABLE "users" ADD "a" integer, ADD "b" integer', %w[users], :other],
    ['ALTER TABLE "tmp_a" ADD CONSTRAINT "fk_rails_2" FOREIGN KEY ("user_id") REFERENCES "users" ("id") ON UPDATE CASCADE', %w[tmp_a users], :other],
    ['ALTER TABLE "tmp_a" RENAME TO "tmp_b"', %w[tmp_a tmp_b], :other],
    ['CREATE INDEX "index_users_on_name" ON "users" ("name")', %w[users], :other],
    ["CREATE INDEX `index_users_on_name` ON `users` (`name`)", %w[users], :other],
    ['CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS "ix" ON ONLY "users" USING btree ("name")', %w[users], :other],
    ["DROP INDEX `index_users_on_name` ON `users`", %w[users], :other],
    ['DROP INDEX "index_users_on_name"', [], :other],
    ['DROP TABLE IF EXISTS "tmp_b" CASCADE', %w[tmp_b], :other],
    # hand-written
    ["CREATE TABLE t (id int REFERENCES users, name text)", %w[t users], :other],
    ["CREATE TEMP TABLE tmp_y AS SELECT * FROM orders", %w[tmp_y orders], :other],
    ["DROP TABLE a, b", %w[a b], :other],
    ["LOCK TABLE users IN ACCESS SHARE MODE", %w[users], :other],
  ]

  corpus "postgres TABLE, ROWS FROM and SELECT INTO (hand-written)", [
    ["TABLE users", %w[users], :select],
    ["WITH x AS (SELECT * FROM users) TABLE x", %w[users], :select],
    ["SELECT * FROM ROWS FROM (generate_series(1, 2)) AS g(n) JOIN users ON true", %w[users], :select],
    ["SELECT * INTO TEMP tmp_x FROM users", %w[tmp_x users], :select],
    ["SELECT * INTO UNLOGGED TABLE tmp_x FROM users", %w[tmp_x users], :select],
    ["INSERT INTO temp (a) VALUES (1)", %w[temp], :insert],
    ["SELECT t.index, index FROM users t JOIN orders ON 1 = 1", %w[users orders], :select],
    ["SELECT * FROM `users` USE INDEX (ix) JOIN `orders` ON 1 = 1", %w[users orders], :select],
  ]

  corpus "no tables", [
    ["SELECT 1", [], :select],
    ["SELECT NOW()", [], :select],
    ["BEGIN", [], :other],
    ["SAVEPOINT active_record_1", [], :other],
    ["PRAGMA foreign_keys = ON", [], :other],
    ["", [], :other],
    ["   ", [], :other],
  ]

  corpus "malformed input", [
    ["SELECT * FROM (users", %w[users], :select],
    ["SELECT * FROM users)) JOIN orders ON 1 = 1", %w[users orders], :select],
    ["SELECT * FROM", [], :select],
    ["SELECT * FROM users WHERE name = 'unterminated FROM orders", %w[users], :select],
    ['SELECT * FROM "unterminated', %w[unterminated], :select],
    ["WITH", [], :other],
    ["WITH x AS (", [], :other],
    ["(((", [], :other],
  ]

  # [sql, write_tables]
  describe "write_tables" do
    {
      "inserts" => [
        ['INSERT INTO "users" ("name") VALUES (?) RETURNING "id"', %w[users]],
        ["INSERT INTO `users` (`name`) VALUES ('c')", %w[users]],
        ['INSERT INTO "orders" ("id","total","user_id") VALUES (1, 5, 1) ON CONFLICT ("id") DO UPDATE SET "total"=excluded."total" RETURNING "id"', %w[orders]],
        ["INSERT INTO `comments` (`body`,`post_id`) VALUES ('c', 1) AS `comments_values` ON DUPLICATE KEY UPDATE `body`=`comments`.`body`", %w[comments]],
        # hand-written
        ["INSERT INTO archived_orders (id, total) SELECT id, total FROM orders WHERE total = 0", %w[archived_orders]],
        ["INSERT INTO tags (name) SELECT name FROM users ON CONFLICT DO NOTHING", %w[tags]],
        ["INSERT OR REPLACE INTO tags (id, name) VALUES (1, 'x')", %w[tags]],
        ["REPLACE INTO `tags` (`id`, `name`) VALUES (1, 'x')", %w[tags]],
        ["MERGE INTO tags t USING users u ON t.id = u.id WHEN MATCHED THEN UPDATE SET name = u.name", %w[tags]],
        ["MERGE INTO tags t USING users u ON t.id = u.id WHEN MATCHED THEN DELETE WHEN NOT MATCHED THEN INSERT (name) VALUES (u.name)", %w[tags]],
      ],
      "updates" => [
        ['UPDATE "orders" SET "total" = ? WHERE "orders"."user_id" = ?', %w[orders]],
        ["UPDATE `users` SET `users`.`name` = 'z' WHERE `users`.`id` = 1", %w[users]],
        ['UPDATE "orders" SET "total" = ? WHERE ("orders"."id") IN (SELECT "orders"."id" FROM "orders" INNER JOIN "users" ON "users"."id" = "orders"."user_id" WHERE "users"."name" = ?)', %w[orders]],
        ['UPDATE "orders" AS "__active_record_update_alias" SET "total" = ? FROM "orders" INNER JOIN "users" ON "users"."id" = "orders"."user_id" WHERE "orders"."id" = "__active_record_update_alias"."id"', %w[orders]],
        # mysql multi-table: the tables the SET targets name, or every table
        # before SET when a target is unqualified
        ["UPDATE `orders` INNER JOIN `users` ON `users`.`id` = `orders`.`user_id` SET `orders`.`total` = 8 WHERE `users`.`name` = 'a'", %w[orders]],
        ["UPDATE `users` INNER JOIN `posts` ON `posts`.`user_id` = `users`.`id` SET `users`.`name` = 'y' WHERE `posts`.`title` = 'x'", %w[users]],
        ["UPDATE `posts` INNER JOIN `users` ON `users`.`id` = `posts`.`user_id` SET title = 'z' WHERE `users`.`name` = 'a'", %w[posts users]],
        # hand-written
        ["UPDATE orders o, users u SET o.total = 0 WHERE o.user_id = u.id", %w[orders]],
        ["UPDATE users u JOIN posts p ON p.user_id = u.id SET u.name = 'y', p.title = 'z'", %w[users posts]],
        ["UPDATE users u JOIN posts p ON p.user_id = u.id SET u.name = (SELECT MAX(title) FROM posts), u.n = COALESCE(p.n, 1) WHERE p.id = 1", %w[users]],
        ["UPDATE users u JOIN posts p ON p.user_id = u.id SET u.name = 'y', title = 'z'", %w[users posts]],
        ["UPDATE users u JOIN posts p ON p.user_id = u.id SET x.name = 'y'", %w[users posts]],
        ["UPDATE users u JOIN posts p ON p.user_id = u.id SET (u.a, u.b) = (1, 2)", %w[users posts]],
        ["UPDATE db.users JOIN posts ON 1 = 1 SET db.users.name = 'y'", %w[db.users]],
        ["UPDATE orders SET total = (SELECT COUNT(*) FROM payments)", %w[orders]],
        ["UPDATE orders SET total = p.amount FROM payments p WHERE p.order_id = orders.id", %w[orders]],
        ["UPDATE ONLY orders SET total = 1", %w[orders]],
        ["UPDATE OR IGNORE orders SET total = 1", %w[orders]],
        ["UPDATE LOW_PRIORITY IGNORE orders SET total = 1", %w[orders]],
        ["UPDATE (orders JOIN users ON users.id = orders.user_id) SET orders.total = 0", %w[orders]],
        ["DELETE FROM (orders) WHERE id IN (SELECT order_id FROM payments)", %w[orders]],
        # a SET target's alias names the table bound to it at the UPDATE's level
        ["UPDATE orders JOIN (SELECT id FROM orders p) s ON s.id = orders.id JOIN payments p ON p.order_id = orders.id SET p.amount = 0", %w[payments]],
        ["UPDATE (orders o JOIN users u ON u.id = o.user_id) SET o.total = 0", %w[orders]],
      ],
      "deletes" => [
        ['DELETE FROM "payments" WHERE "payments"."amount" = ?', %w[payments]],
        ['DELETE FROM "posts" WHERE "posts"."user_id" IN (SELECT "users"."id" FROM "users" WHERE "users"."name" = $1)', %w[posts]],
        ["DELETE FROM `posts` WHERE `posts`.`user_id` IN (SELECT `users`.`id` FROM `users` WHERE `users`.`name` = 'a')", %w[posts]],
        ["DELETE `payments` FROM `payments` INNER JOIN `orders` ON `orders`.`id` = `payments`.`order_id` WHERE `orders`.`total` = 0", %w[payments]],
        # hand-written
        ["DELETE p FROM payments p JOIN orders o ON o.id = p.order_id", %w[payments]],
        ["DELETE FROM payments USING orders WHERE orders.id = payments.order_id", %w[payments]],
        ["DELETE FROM ONLY payments WHERE amount = 0", %w[payments]],
        ["DELETE FROM t1, t2 USING t1 JOIN t2 JOIN t3 WHERE t1.id = t2.id", %w[t1 t2]],
        ["DELETE p FROM (SELECT id FROM orders p) s JOIN payments p ON p.id = s.id", %w[payments]],
      ],
      "truncate" => [
        ['TRUNCATE TABLE "tags"', %w[tags]],
        ["TRUNCATE TABLE `tags`", %w[tags]],
        ["TRUNCATE ONLY tags, comments RESTART IDENTITY CASCADE", %w[tags comments]],
      ],
      "CTEs" => [
        ["WITH tags AS (SELECT 1) INSERT INTO tags (name) VALUES ('a')", %w[tags]],
        ["WITH users AS (SELECT * FROM orders) UPDATE users SET name = 'x'", %w[users]],
        ["WITH s AS (SELECT id FROM users) DELETE FROM orders WHERE user_id IN (SELECT id FROM s)", %w[orders]],
        ["WITH d AS (DELETE FROM orders RETURNING *) INSERT INTO archived_orders SELECT * FROM d", %w[orders archived_orders]],
        ["WITH u AS (UPDATE orders SET total = 1 RETURNING id) SELECT * FROM u", %w[orders]],
      ],
      "reads" => [
        ['SELECT "users".* FROM "users" WHERE "users"."name" = $1 FOR UPDATE', []],
        ["SELECT * FROM users FOR NO KEY UPDATE", []],
        ['SELECT "posts".* FROM "posts" WHERE "posts"."user_id" IN (SELECT "users"."id" FROM "users")', []],
        ['ALTER TABLE "tmp_a" ADD CONSTRAINT "fk" FOREIGN KEY ("user_id") REFERENCES "users" ("id") ON UPDATE CASCADE ON DELETE CASCADE', []],
        ["BEGIN", []],
        ["SELECT * FROM users WHERE name = 'C:\\' OR name = ' insert into audit '", []],
      ],
    }.each do |kind, cases|
      context kind do
        cases.each do |sql, writes|
          it sql do
            expect(described_class.write_tables(sql)).to eq writes
          end
        end
      end
    end
  end

  describe "operation" do
    it "reads lowercase keywords and leading parens" do
      expect(described_class.operation("  update users set name = 1")).to eq :update
      expect(described_class.operation("((SELECT 1))")).to eq :select
    end

    it "reports writable CTEs by their outer statement" do
      expect(described_class.operation("WITH d AS (DELETE FROM orders RETURNING *) SELECT * FROM d")).to eq :select
    end

    it "is :other for statements it doesn't classify" do
      expect(described_class.operation("EXPLAIN SELECT 1")).to eq :other
      expect(described_class.operation("REPLACE INTO users (id) VALUES (1)")).to eq :other
    end
  end

  describe "fingerprint" do
    def fingerprint(sql) = described_class.fingerprint(sql)

    it "replaces literals and placeholders" do
      expect(fingerprint("SELECT `users`.* FROM `users` WHERE `users`.`name` = 'it\\'s' AND `users`.`id` = 12 LIMIT 1"))
        .to eq "SELECT `users`.* FROM `users` WHERE `users`.`name` = ? AND `users`.`id` = ? LIMIT ?"
      expect(fingerprint('SELECT * FROM "users" WHERE "id" = $1 AND "active" = TRUE AND x = -1.5e3 AND y = :name'))
        .to eq 'SELECT * FROM "users" WHERE "id" = ? AND "active" = ? AND x = ? AND y = ?'
    end

    it "keeps identifiers, keywords and casts" do
      expect(fingerprint('select "t"."a"::int FROM t WHERE b IS NULL')).to eq 'select "t"."a"::int FROM t WHERE b IS NULL'
    end

    it "matches includes loads with IN lists of different lengths" do
      expect(fingerprint('SELECT "posts".* FROM "posts" WHERE "posts"."user_id" IN (?, ?)'))
        .to eq fingerprint('SELECT "posts".* FROM "posts" WHERE "posts"."user_id" IN (?, ?, ?)')
      expect(fingerprint('SELECT "posts".* FROM "posts" WHERE "posts"."user_id" IN ($1, $2)'))
        .to eq 'SELECT "posts".* FROM "posts" WHERE "posts"."user_id" IN (?)'
      expect(fingerprint("SELECT `users`.* FROM `users` WHERE `users`.`name` IN ('a', 'b', 'c')"))
        .to eq fingerprint("SELECT `users`.* FROM `users` WHERE `users`.`name` IN ('d')")
    end

    it "matches insert_all calls with different row counts" do
      two = 'INSERT INTO "comments" ("body","post_id") VALUES (\'c\', 1), (\'d\', 1) ON CONFLICT  DO NOTHING RETURNING "id"'
      three = 'INSERT INTO "comments" ("body","post_id") VALUES (\'c\', 1), (\'d\', 1), (\'e\', 2) ON CONFLICT  DO NOTHING RETURNING "id"'

      expect(fingerprint(two)).to eq 'INSERT INTO "comments" ("body","post_id") VALUES (?) ON CONFLICT DO NOTHING RETURNING "id"'
      expect(fingerprint(three)).to eq fingerprint(two)
      expect(fingerprint("INSERT INTO `posts` (`title`) VALUES ('C:\\\\'), ('it\\'s') AS `posts_values`"))
        .to eq "INSERT INTO `posts` (`title`) VALUES (?) AS `posts_values`"
    end

    it "reads a minus that touches a number, but not the value before it, as its sign" do
      expect(fingerprint("SELECT * FROM orders WHERE total > -1")).to eq fingerprint("SELECT * FROM orders WHERE total > 5")
      expect(fingerprint("SELECT * FROM orders WHERE total IN (-1, 2)")).to eq "SELECT * FROM orders WHERE total IN (?)"
      expect(fingerprint("SELECT * FROM t WHERE a BETWEEN -5 AND -1 OR b = (-2)"))
        .to eq "SELECT * FROM t WHERE a BETWEEN ? AND ? OR b = (?)"
      expect(fingerprint("UPDATE t SET n = COALESCE(n, 0) - 1, m = m-1, k = (k)-1"))
        .to eq "UPDATE t SET n = COALESCE(n, ?) - ?, m = m-?, k = (k)-?"
    end

    it "folds nested and deeply nested lists" do
      expect(fingerprint("SELECT * FROM t WHERE (a, b) IN ((1, 2), (3, 4)) AND c IN (((5)))"))
        .to eq "SELECT * FROM t WHERE (a, b) IN ((?), (?)) AND c IN (((?)))"
      expect(fingerprint("SELECT * FROM t WHERE x IN (SELECT 1) AND y IN (1, 2)"))
        .to eq "SELECT * FROM t WHERE x IN (SELECT ?) AND y IN (?)"
      expect(fingerprint("SELECT (1 FROM t")).to eq "SELECT (? FROM t"
      expect(fingerprint("SELECT 1) FROM t")).to eq "SELECT ?) FROM t"
    end

    it "keeps rows that aren't all literals" do
      expect(fingerprint("INSERT INTO t (a, b) VALUES (DEFAULT, 1), (DEFAULT, 2)"))
        .to eq "INSERT INTO t (a, b) VALUES (DEFAULT, ?), (DEFAULT, ?)"
    end

    it "drops comments and query-log tags" do
      expect(fingerprint('/*app:x*/ SELECT "users".* FROM "users" /*line:12*/'))
        .to eq fingerprint('SELECT "users".* FROM "users" /*line:99*/')
      expect(fingerprint('SELECT "users".* FROM "users" /*line:12*/')).to eq 'SELECT "users".* FROM "users"'
    end

    it "reads backslash escapes only after a backtick identifier" do
      expect(fingerprint("SELECT * FROM users WHERE name = '`' OR name = 'C:\\' OR id = 1"))
        .to eq "SELECT * FROM users WHERE name = ? OR name = ? OR id = ?"
      expect(fingerprint("SELECT * FROM `users` WHERE name = 'it\\'s' OR id = 1"))
        .to eq "SELECT * FROM `users` WHERE name = ? OR id = ?"
    end

    it "replaces dollar-quoted strings" do
      expect(fingerprint("SELECT $$it's$$, $a$x$a$ FROM users")).to eq "SELECT ?, ? FROM users"
    end

    it "keeps text after multibyte characters" do
      expect(fingerprint("SELECT 'é' FROM users JOIN orders USING (id)")).to eq "SELECT ? FROM users JOIN orders USING (id)"
    end

    it "squishes whitespace" do
      expect(fingerprint("  SELECT *\n\tFROM   users  ")).to eq "SELECT * FROM users"
    end

    it "keeps different statements apart" do
      expect(fingerprint("SELECT * FROM users WHERE id = 1")).not_to eq fingerprint("SELECT * FROM users WHERE id IS NULL")
      expect(fingerprint("SELECT * FROM users")).not_to eq fingerprint("SELECT * FROM orders")
    end
  end

  describe "elide_insert" do
    def elide(sql) = described_class.elide_insert(described_class.fingerprint(sql))

    {
      "sqlite" => ['INSERT INTO "orders" ("user_id", "total") VALUES (?, ?) RETURNING "id"', 'INSERT INTO "orders" (...) VALUES (?)'],
      "postgres" => ['INSERT INTO "shop"."orders" ("user_id", "total") VALUES ($1, $2) RETURNING "id", "token"', 'INSERT INTO "shop"."orders" (...) VALUES (?)'],
      "mysql, whose inlined values include NULL" => ["INSERT INTO `orders` (`user_id`, `note`) VALUES (1, NULL)", "INSERT INTO `orders` (...) VALUES (?)"],
      "quoted names holding parens" => ['INSERT INTO "a (b)" ("c)", "d") VALUES (1, 2)', 'INSERT INTO "a (b)" (...) VALUES (?)'],
      "one column" => ['INSERT INTO "users" ("name") VALUES (?)', 'INSERT INTO "users" (...) VALUES (?)'],
      "several rows, with defaults and timestamps" => [
        'INSERT INTO "t" ("a", "b", "c") VALUES (1, DEFAULT, CURRENT_TIMESTAMP), (NULL, 2, CURRENT_TIMESTAMP)', 'INSERT INTO "t" (...) VALUES (?)',
      ],
      "a row that queries" => [
        "INSERT INTO t (a, b) VALUES (1, (SELECT MAX(id) FROM users)), (2, 3)", "INSERT INTO t (...) VALUES (?, (SELECT MAX(id) FROM users)), (?)",
      ],
      "INSERT ... SELECT" => ["INSERT INTO t (a, b) SELECT a, b FROM s WHERE a = 1", "INSERT INTO t (...) SELECT a, b FROM s WHERE a = ?"],
      "INSERT ... SELECT ... RETURNING" => ["INSERT INTO t (a) SELECT a FROM s WHERE a = 1 RETURNING id, a", "INSERT INTO t (...) SELECT a FROM s WHERE a = ?"],
      "RETURNING up to the next statement" => ["INSERT INTO t (a) VALUES (1) RETURNING (id); SELECT 1", "INSERT INTO t (...) VALUES (?); SELECT ?"],
      "RETURNING after no columns" => ['INSERT INTO "t" DEFAULT VALUES RETURNING "id"', 'INSERT INTO "t" DEFAULT VALUES'],
      "RETURNING but not the word in a value or a quoted name" => [
        %q(INSERT INTO "returning" ("returning") SELECT "returning" FROM "s" WHERE a = 'x RETURNING y' AND b = 1 RETURNING "returning"),
        'INSERT INTO "returning" (...) SELECT "returning" FROM "s" WHERE a = ? AND b = ?',
      ],
      "a skipped duplicate" => ["INSERT IGNORE INTO `t` (`a`) VALUES (1)", "INSERT IGNORE INTO `t` (...) VALUES (?)"],
      "an alias and OVERRIDING" => ["INSERT INTO t AS x (a) OVERRIDING SYSTEM VALUE VALUES (1)", "INSERT INTO t AS x (...) OVERRIDING SYSTEM VALUE VALUES (?)"],
      "an insert in a CTE, keeping the RETURNING the statement reads" => [
        "WITH n AS (INSERT INTO t (a, b) VALUES (1, 2) RETURNING id) INSERT INTO s (c) SELECT id FROM n RETURNING id",
        "WITH n AS (INSERT INTO t (...) VALUES (?) RETURNING id) INSERT INTO s (...) SELECT id FROM n",
      ],
      "ON CONFLICT, keeping what decides and does the update" => [
        'INSERT INTO "t" ("id","a") VALUES (1, 2) ON CONFLICT ("id") DO UPDATE SET "a"=excluded."a" RETURNING "id"',
        'INSERT INTO "t" (...) VALUES (?) ON CONFLICT ("id") DO UPDATE SET "a"=excluded."a"',
      ],
      "ON DUPLICATE KEY UPDATE, keeping the update" => [
        "INSERT INTO `t` (`id`,`a`) VALUES (1, 2) AS `t_values` ON DUPLICATE KEY UPDATE `a`=`t_values`.`a`, `b`=VALUES(`b`)",
        "INSERT INTO `t` (...) VALUES (?) AS `t_values` ON DUPLICATE KEY UPDATE `a`=`t_values`.`a`, `b`=VALUES(`b`)",
      ],
    }.each do |label, (sql, expected)|
      it("elides #{label}") { expect(elide(sql)).to eq expected }
    end

    it "leaves every other statement as it is" do
      [
        'UPDATE "t" SET "a" = ? WHERE "id" = ? RETURNING "a"',
        'DELETE FROM "t" WHERE "id" = ? RETURNING "a"',
        'WITH n AS (INSERT INTO t (...) VALUES (?) RETURNING id) SELECT id FROM n',
        "INSERT INTO `t` () VALUES ()",
        "INSERT INTO t (SELECT a, b FROM s)",
        "INSERT INTO t VALUES (?)",
        'UPDATE "t" SET "a" = ? WHERE "t"."id" IN (?)',
        'SELECT COUNT(*) FROM "t" WHERE ("a", "b") IN ((?), (?))',
        "CREATE TABLE t (a int, b int)",
        "INSERT INTO t (a, b",
        "INSERT INTO",
        "",
      ].each { |sql| expect(elide(sql)).to eq sql }
    end
  end

  describe "strip_comments" do
    def strip(sql) = described_class.strip_comments(sql)

    it "removes block comments, line comments and query-log tags" do
      expect(strip('/*controller:api_posts*/ SELECT "users".* FROM "users" /*line:12*/')).to eq 'SELECT "users".* FROM "users"'
      expect(strip("SELECT * FROM users -- JOIN posts\nWHERE id = 1")).to eq "SELECT * FROM users\nWHERE id = 1"
      expect(strip("SELECT * FROM users/**/JOIN/**/orders ON 1 = 1")).to eq "SELECT * FROM users JOIN orders ON 1 = 1"
    end

    it "nests block comments when the nesting closes" do
      expect(strip("SELECT /* a /* b */ FROM posts */ * FROM users")).to eq "SELECT * FROM users"
      expect(strip("SELECT /* a /* b */ * FROM users")).to eq "SELECT * FROM users"
      expect(strip("SELECT /* see /* note */ id FROM payments WHERE 'x' <> '*/'")).to eq "SELECT id FROM payments WHERE 'x' <> '*/'"
    end

    it "leaves string literals and quoted names intact" do
      sql = %q(SELECT '/* posts */', "a--b" FROM users WHERE name = '-- x' AND path = E'\\\\' /* tag */)
      expect(strip(sql)).to eq %q(SELECT '/* posts */', "a--b" FROM users WHERE name = '-- x' AND path = E'\\\\')
    end

    it "strips only comments every backslash reading sees" do
      sql = "SELECT * FROM users WHERE note = 'it\\'s -- fine' AND id IN (SELECT user_id FROM payments)"
      expect(strip(sql)).to eq sql
      expect(strip("SELECT * FROM users WHERE path = 'C:\\\\' /* tag */")).to eq "SELECT * FROM users WHERE path = 'C:\\\\'"
    end

    it "returns SQL without comments unchanged" do
      sql = "SELECT *\n  FROM users"
      expect(strip(sql)).to eq sql
    end
  end

  describe "totality" do
    it "never raises" do
      random = Random.new(42)
      alphabet = ["(", ")", "'", '"', "`", "[", "]", "\\", "/*", "*/", "--", "$1", "?", ":", "::", ",", ".", " ", "\n",
                  "FROM", "JOIN", "WITH", "AS", "UPDATE", "USING", "INTO", "SELECT", "VALUES", "x", "1", "é"]

      500.times do
        sql = Array.new(random.rand(30)) { alphabet.sample(random:) }.join
        expect { described_class.tables(sql) }.not_to raise_error, sql
        expect { described_class.operation(sql) }.not_to raise_error, sql
        expect { described_class.fingerprint(sql) }.not_to raise_error, sql
        expect { described_class.elide_insert(sql) }.not_to raise_error, sql
        expect { described_class.strip_comments(sql) }.not_to raise_error, sql
        expect { described_class.write_tables(sql) }.not_to raise_error, sql
      end
    end

    it "accepts binary and invalid encodings" do
      sql = "SELECT * FROM users WHERE data = '\xFF\xFE'".b

      expect(described_class.tables(sql)).to eq %w[users]
      expect(described_class.tables("SELECT * FROM users WHERE x = '\xFF'")).to eq %w[users]
      expect(described_class.fingerprint(sql)).to eq "SELECT * FROM users WHERE data = ?"
    end
  end
end
