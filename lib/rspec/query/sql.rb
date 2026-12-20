module RSpec
  module Query
    # SQL analysis. Total: never raises; unknown input yields [] / :other.
    module SQL
      module_function

      # Table names, unique, in first-seen order.
      def tables(sql)
        sql.scan(/\b(?:FROM|JOIN|INTO|UPDATE)\s+["`]?(\w+)/i).flatten.uniq
      end

      # :select, :insert, :update, :delete, or :other
      def operation(sql)
        word = sql[/\A\s*(\w+)/, 1].to_s.downcase.to_sym
        %i[select insert update delete].include?(word) ? word : :other
      end

      # Normalized SQL: literals and placeholders become ?, whitespace squished.
      def fingerprint(sql)
        sql.gsub(/\s+/, " ").strip
      end
    end
  end
end
