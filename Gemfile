source "https://rubygems.org"

gemspec

gem "sqlite3", ">= 2.1"

# adapter CI jobs opt in with BUNDLE_WITH
group :postgres, optional: true do
  gem "pg"
end

group :mysql, optional: true do
  gem "mysql2"
end
