module RSpec
  module Query
    # Renders captured queries for failure messages and Queries#inspect.
    module Formatter
      module_function

      # One entry per query; `marked` ones (the cause of a failure) get a `*`.
      #
      #   * SELECT "users".* FROM "users" WHERE "users"."id" = ?  [1]  (users)
      #       from app/models/user.rb:12
      def list(queries, marked: [])
        databases = several_databases?
        queries.map do |query|
          marker = marked.include?(query) ? "*" : "-"
          entry("  #{marker} #{line(query, databases:)}", query.backtrace.first(1))
        end.join("\n")
      end

      # Databases are named only in an app with more than one.
      def several_databases?
        ActiveRecord::Base.connection_handler.connection_pool_list(:all).map { |pool| pool.db_config.name }.uniq.size > 1
      end

      # "audits @animals" when databases are named.
      def with_database(text, query, databases)
        databases && query.database ? "#{text} @#{query.database}" : text
      end

      # An N+1 group: its size, the shared fingerprint and the full call site.
      def group(queries)
        first = queries.first
        entry("  #{queries.size}x #{first.fingerprint}", first.call_stack)
      end

      def line(query, databases: false)
        parts = [query.sql]
        parts << query.binds.inspect if query.binds.any?
        parts << "(#{with_database(query.tables.empty? ? "no tables" : query.tables.join(", "), query, databases)})"
        parts << "(other thread)" if query.thread != Thread.current
        parts.join("  ")
      end

      def entry(head, frames)
        return head if frames.empty?

        first, *rest = frames
        [head, "      from #{first}", *rest.map { |frame| "           #{frame}" }].join("\n")
      end

      def pluralize(count, noun)
        return "#{count} #{noun}" if count == 1

        "#{count} #{noun.end_with?("y") ? "#{noun.chop}ies" : "#{noun}s"}"
      end

      def sentence(words, joiner)
        return words.join if words.size < 2

        "#{words[0..-2].join(", ")} #{joiner} #{words.last}"
      end
    end
  end
end
