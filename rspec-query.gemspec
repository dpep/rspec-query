require_relative "lib/rspec/query/version"

Gem::Specification.new do |s|
  s.name        = "rspec-query"
  s.version     = RSpec::Query::VERSION
  s.authors     = ["Daniel Pepper"]
  s.description = "RSpec matchers for ActiveRecord queries: which tables a block touches, how often, and whether it has an N+1, plus query snapshots"
  s.files       = `git ls-files * ':!:spec' ':!:gemfiles'`.split("\n")
  s.homepage    = "https://github.com/dpep/rspec-query"
  s.license     = "MIT"
  s.summary     = "RSpec matchers for ActiveRecord queries"

  s.metadata = {
    "bug_tracker_uri" => "#{s.homepage}/issues",
    "changelog_uri" => "#{s.homepage}/blob/main/CHANGELOG.md",
    "documentation_uri" => "#{s.homepage}/tree/main/docs",
    "rubygems_mfa_required" => "true",
    "source_code_uri" => s.homepage,
  }

  s.required_ruby_version = ">= 3.3"

  s.add_dependency "activerecord", ">= 7.1"
  s.add_dependency "rspec-core", ">= 3"
  s.add_dependency "rspec-expectations", ">= 3"

  s.add_development_dependency "debug", ">= 1"
  s.add_development_dependency "rspec", ">= 3.10"
  s.add_development_dependency "rspec-debugging"
  s.add_development_dependency "simplecov", ">= 1"
end
