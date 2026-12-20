# cause_n_plus_one

[README](../README.md) · [query](query.md) · [cause_n_plus_one](n-plus-one.md) · [capture_queries](capture-queries.md) · [comparison](comparison.md)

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

Narrowing also helps with batches. `find_each` and `in_batches` over at least
twice their batch size (1,000 by default) repeat the next-page query, so
they're flagged too. Narrow with `.on` or `.matching` to look past it.

`to cause_n_plus_one` pins a known N+1, so you hear about it when someone fixes
it:

```ruby
expect { User.all.each { |user| user.posts.to_a } }.to cause_n_plus_one.on(Post)
```
