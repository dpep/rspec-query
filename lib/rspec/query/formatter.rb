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
        queries.map do |query|
          marker = marked.include?(query) ? "*" : "-"
          entry("  #{marker} #{line(query)}", query.backtrace.first(1))
        end.join("\n")
      end

      # An N+1 group: its size, the shared fingerprint and the full call site.
      def group(queries)
        first = queries.first
        # Blocks on one line yield repeated frames, since frames carry no labels.
        entry("  #{queries.size}x #{first.fingerprint}", first.backtrace.chunk_while { |a, b| a == b }.map(&:first))
      end

      def line(query)
        parts = [query.sql]
        parts << query.binds.inspect if query.binds.any?
        parts << (query.tables.empty? ? "(no tables)" : "(#{query.tables.join(", ")})")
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
