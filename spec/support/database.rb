require "active_record"

# CI's postgres and mysql jobs set DATABASE_URL
ActiveRecord::Base.establish_connection(
  ENV.fetch("DATABASE_URL") { { adapter: "sqlite3", database: ":memory:" } },
)
ActiveRecord::Migration.verbose = false

ActiveRecord::Schema.define do
  create_table :users, force: true do |t|
    t.string :name
  end

  create_table :posts, force: true do |t|
    t.references :user
    t.string :title
  end

  create_table :comments, force: true do |t|
    t.references :post
    t.references :user
    t.string :body
  end

  create_table :orders, force: true do |t|
    t.references :user
    t.integer :total, default: 0
  end

  create_table :vehicles, force: true do |t|
    t.string :type
  end

  create_table :payments, force: true do |t|
    t.references :order
    t.integer :amount, default: 0
  end
end

class User < ActiveRecord::Base
  has_many :posts
  has_many :comments
  has_many :orders
end

class Post < ActiveRecord::Base
  belongs_to :user
  has_many :comments
end

class Comment < ActiveRecord::Base
  belongs_to :post
  belongs_to :user
end

class Order < ActiveRecord::Base
  belongs_to :user
  has_many :payments
end

class Payment < ActiveRecord::Base
  belongs_to :order
end

class ApplicationRecord < ActiveRecord::Base
  self.abstract_class = true
end

class Vehicle < ApplicationRecord
end

class Car < Vehicle
end

class Truck < Vehicle
end
