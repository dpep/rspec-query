require "active_record"

# CI's postgres and mysql jobs set DATABASE_URL for the primary database.
# animals is a second database, with its own audits table and a replica.
ActiveRecord::Base.configurations = {
  ActiveRecord::ConnectionHandling::DEFAULT_ENV.call => {
    "primary" => ENV.fetch("DATABASE_URL") { { "adapter" => "sqlite3", "database" => ":memory:" } }
      .then { |config| config.is_a?(String) ? { "url" => config } : config },
    "animals" => { "adapter" => "sqlite3", "database" => ":memory:" },
    "animals_replica" => { "adapter" => "sqlite3", "database" => ":memory:", "replica" => true },
  },
}
ActiveRecord::Base.establish_connection(:primary)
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

  create_table :audits, force: true do |t|
    t.string :note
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

class Audit < ActiveRecord::Base
end

class AnimalsRecord < ActiveRecord::Base
  self.abstract_class = true
  connects_to database: { writing: :animals, reading: :animals_replica }
end

# the same table name as Audit, in the animals database
class AnimalAudit < AnimalsRecord
  self.table_name = "audits"
end

# raw, since AR refuses DDL on the reading role
%i[writing reading].each do |role|
  AnimalsRecord.connected_to(role:) do
    AnimalsRecord.connection.raw_connection.execute("CREATE TABLE audits (id integer PRIMARY KEY, note varchar)")
  end
end
