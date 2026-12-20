require "active_record"

ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Migration.verbose = false

ActiveRecord::Schema.define do
  create_table :users do |t|
    t.string :name
  end

  create_table :posts do |t|
    t.references :user
    t.string :title
  end

  create_table :comments do |t|
    t.references :post
    t.references :user
    t.string :body
  end

  create_table :orders do |t|
    t.references :user
    t.integer :total, default: 0
  end

  create_table :payments do |t|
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
