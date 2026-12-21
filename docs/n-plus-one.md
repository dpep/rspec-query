# cause_n_plus_one

[README](../README.md) · [query](query.md) · [cause_n_plus_one](n-plus-one.md) · [snapshots](snapshots.md) · [capture_queries](capture-queries.md) · [comparison](comparison.md)

```ruby
expect { User.all.each { |user| user.posts.to_a } }.not_to cause_n_plus_one
```

```
expected block not to cause N+1 queries, but found 1:
  2x SELECT "posts".* FROM "posts" WHERE "posts"."user_id" = ?
      from spec/users_spec.rb:7
```

`found 1` is the number of N+1s; `2x` is how often that one query ran.

An N+1 is the same read, repeated from the same call stack: two or more SELECTs
with the same SQL once values become `?`, run from the same lines of your code.
A loop over an unloaded association does that, and so does a method that
recurses and queries at each level.

The same lookup on two different lines isn't an N+1. Neither are writes, which
are often repeated on purpose.

An N+1 needs at least two rows to show up. With one, nothing repeats, and
`not_to cause_n_plus_one` passes whatever the code does. Seed two or more, and
if the loop branches, enough for one branch to run twice.

Preload, and it passes:

```ruby
expect { User.includes(:posts).each { |user| user.posts.to_a } }.not_to cause_n_plus_one
```

After `includes`, use `size`, not `count`. `count` always runs a `COUNT` query,
so it's an N+1 even with the association loaded:

```ruby
expect { Post.includes(:comments).each { |post| post.comments.count } }.to cause_n_plus_one
expect { Post.includes(:comments).each { |post| post.comments.size } }.not_to cause_n_plus_one
```

`.on` narrows to N+1s that touch the given tables or models, or match the given
patterns. List every target in one call.
[`.matching`](query.md#narrowing-with-matching) narrows by SQL:

```ruby
expect { get "/users" }.not_to cause_n_plus_one.on(:posts, :comments)
expect { get "/users" }.not_to cause_n_plus_one.on(Post).matching(/user_id/)
```

`.except` is the mirror of `.on`: it leaves out N+1s that touch the given
tables or models, or match the given patterns, so you can allow a known N+1 and
guard the rest. A join touches every table it names. `.on`, `.except` and
`.matching` combine:

```ruby
expect { get "/users" }.not_to cause_n_plus_one.except(:comments)  # a known N+1; guard the rest
```

Narrowing also helps with batches. `find_each` and `in_batches` over at least
twice their batch size (1,000 by default) repeat the next-page query, so
they're flagged too. Narrow with `.on`, `.except` or `.matching` to look past
it.

`to cause_n_plus_one` pins a known N+1, so you hear about it when someone fixes
it:

```ruby
expect { User.all.each { |user| user.posts.to_a } }.to cause_n_plus_one.on(Post)
```

When it fails because no query repeated, the N+1 is likely fixed: remove the
pin, or change it to `not_to` to keep it fixed.


## Threads, requests and jobs

An N+1 repeats within one database, and within one request or job. Rails gives
each request its own executor run, and each job a queue adapter performs, as
with the `:inline` adapter or inside `perform_enqueued_jobs { }`. So a
once-per-page query on two page loads isn't an N+1, even from a Capybara server
thread, while an N+1 inside one page is still caught. Queries outside any run
group together: a loop in the spec, fan-out over `Thread.new`, or jobs run with
`perform_now` or flushed by `perform_enqueued_jobs` without a block. The same
read on two databases isn't an N+1 either.

A `load_async` query that runs in the background takes the call site of the
line that uses its result, so two of them used on one line look like an N+1.
[What counts](query.md#what-counts) says when it runs in the background.


## strict_loading

In `:raise` mode, `strict_loading` raises on the first lazy load, before
anything repeats, so `cause_n_plus_one` gets an error instead of queries, with
`to` or `not_to`. In tests, set
`config.active_record.action_on_strict_loading_violation = :log` in
`config/environments/test.rb`; the lazy loads then run, and the matcher sees
them.
