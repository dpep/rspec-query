require "strscan"

module RSpec
  module Query
    # SQL analysis over one tokenizer, shared by sqlite, postgres and mysql.
    # Total: never raises; unknown input yields [] / :other.
    module SQL
      Token = Struct.new(:type, :value, :raw, :space)

      OPERATIONS = {
        "SELECT" => :select,
        "INSERT" => :insert,
        "UPDATE" => :update,
        "DELETE" => :delete,
      }.freeze

      # Unquoted words that can't be a table name or alias.
      KEYWORDS = %w[
        AND AS CROSS DEFAULT DELETE EXCEPT FETCH FOR FORCE FROM FULL GROUP HAVING
        IGNORE INNER INSERT INTERSECT INTO JOIN LATERAL LEFT LIMIT LOCK NATURAL
        NOT OF OFFSET ON OR ORDER OUTER PARTITION RETURNING RIGHT SELECT SET
        STRAIGHT_JOIN TABLESAMPLE UNION UPDATE USE USING VALUES WHERE WINDOW WITH
      ].to_set.freeze

      LITERALS = %i[string number placeholder].freeze

      module Lexicon
        private

        def word?(token, *words)
          token&.type == :word && words.any? { |w| token.value.casecmp?(w) }
        end

        def punct?(token, char)
          token&.type == :punct && token.value == char
        end

        # A token that can name a table or alias.
        def name?(token)
          token&.type == :ident || (token&.type == :word && !KEYWORDS.include?(token.value.upcase))
        end
      end
      extend Lexicon

      module_function

      # Table names, unique, in first-seen order. CTE names are left out.
      def tables(sql)
        TableWalker.new(tokenize(sql)).call
      end

      # :select, :insert, :update, :delete, or :other
      def operation(sql)
        tokens = tokenize(sql).drop_while { |t| punct?(t, "(") }
        return :other if tokens.empty?
        return OPERATIONS.fetch(tokens.first.value.upcase, :other) unless word?(tokens.first, "WITH")

        # the statement after the CTE list
        depth = 0
        tokens.each do |t|
          depth += 1 if punct?(t, "(")
          depth -= 1 if punct?(t, ")")
          return OPERATIONS[t.value.upcase] if depth <= 0 && t.type == :word && OPERATIONS.key?(t.value.upcase)
        end
        :other
      end

      # Normalized SQL: literals and placeholders become ?, all-? lists (?),
      # repeated VALUES rows one row, comments dropped, whitespace squished.
      def fingerprint(sql)
        out = []
        open = []
        tokenize(sql).each do |t|
          text = LITERALS.include?(t.type) || word?(t, "TRUE", "FALSE") ? "?" : t.raw
          out << [text, t.space]

          if text == "("
            open << (out.size - 1)
          elsif text == ")" && (start = open.pop)
            inner = out[(start + 1)...-1].map(&:first)
            if inner.include?("?") && inner.all? { |x| ["?", "(?)", ","].include?(x) }
              out[start..] = [["(?)", out[start][1]]]
            end
          end
        end

        out.each_with_index do |(text, _), i|
          next unless text.casecmp?("VALUES")

          k = i + 1
          out.slice!(k + 1, 2) while out[k]&.first == "(?)" && out[k + 1]&.first == "," && out[k + 2]&.first == "(?)"
        end

        out.each_with_index.map { |(text, space), i| i > 0 && space ? " #{text}" : text }.join
      end

      # The SQL with comments removed and string literals left as they are.
      def strip_comments(sql)
        sql = normalize(sql)
        comments = []
        tokenize(sql, comments:)
        return sql if comments.empty?

        out = +""
        pos = 0
        comments.each do |from, to|
          out << sql.byteslice(pos, from - pos)
          pos = to
          # one gap where the comment was: keep words apart, don't double spaces
          if sql.byteslice(pos, 1).match?(/\A\s/)
            out.sub!(/[ \t]+\z/, "")
          elsif !out.match?(/\s\z/)
            out << " "
          end
        end
        (out << sql.byteslice(pos..)).strip
      end

      def normalize(sql)
        sql = sql.to_s
        sql = sql.dup.force_encoding(Encoding::UTF_8) unless sql.encoding == Encoding::UTF_8
        sql.valid_encoding? ? sql : sql.scrub
      end
      private_class_method :normalize

      # comments: when given, collects the [start, end] byte range of each comment
      def tokenize(sql, comments: nil)
        sql = normalize(sql)

        # AR's mysql adapters quote identifiers with backticks and escape
        # strings with backslashes; postgres and sqlite do neither.
        backslashes = sql.include?("`")
        # Postgres nests block comments, sqlite and mysql don't. An inner /*
        # nests only while nesting closes; once it hasn't, the first */ ends
        # every comment.
        nesting = true
        s = StringScanner.new(sql)
        tokens = []
        space = false

        until s.eos?
          next space = true if s.skip(/\s+/)

          start = s.pos
          if s.skip(%r{--[^\n]*})
            comments&.push([start, s.pos])
            next space = true
          end

          if s.skip(%r{/\*})
            depth = 1
            depth += s.matched == "/*" ? 1 : -1 while nesting && depth.positive? && s.skip_until(%r{/\*|\*/})
            unless nesting && depth.zero?
              nesting = false
              s.pos = start + 2
              s.skip_until(%r{\*/}) || s.terminate
            end
            comments&.push([start, s.pos])
            next space = true
          end

          type, value =
            if (prefix = s.scan(/[EeNnXxBb]?'/))
              escapes = backslashes || prefix.start_with?("E", "e")
              s.skip(escapes ? /(?>[^'\\]+|''|\\.)*(?:'|\z)/m : /(?>[^']+|'')*(?:'|\z)/m)
              [:string]
            elsif s.scan(/"((?:[^"]|"")*)"?/)
              [:ident, s[1].gsub('""', '"')]
            elsif s.scan(/`((?:[^`]|``)*)`?/)
              [:ident, s[1].gsub("``", "`")]
            elsif s.scan(/\[([[:alpha:]_][^\]]*)\]/)
              [:ident, s[1]]
            elsif s.skip(/::/)
              [:punct]
            elsif s.skip(/\$\d+|\?|:[[:alpha:]_]\w*/)
              [:placeholder]
            elsif s.skip(/0[xX]\h+|\d+(?:\.\d*)?(?:[eE][-+]?\d+)?|\.\d+(?:[eE][-+]?\d+)?/)
              [:number]
            elsif s.skip(/[[:alpha:]_][[:word:]$]*/)
              [:word]
            else
              s.getch
              [:punct]
            end

          raw = sql.byteslice(start, s.pos - start)
          tokens << Token.new(type, value || raw, raw, space)
          space = false
        end

        tokens
      end
      private_class_method :tokenize

      # Walks the tokens with a paren stack. Each open paren is a :query
      # (subquery or CTE body, scanned normally) or an :expr (function args,
      # lists; FROM inside is EXTRACT/TRIM/SUBSTRING syntax, not a table).
      class TableWalker
        include Lexicon

        Frame = Struct.new(:kind, :resume, :cte)

        def initialize(tokens)
          @tokens = tokens
          @found = []
          @ctes = []
          @stack = []
          @state = nil
          @recursive = false
          @pending_cte = nil
        end

        def call
          i = 0
          i = step(i) while i < @tokens.size
          @found
        end

        private

        # Handles the token at i and returns the index of the next one.
        def step(i)
          tok = @tokens[i]

          case @state
          when :into
            # INTO t (cols): the paren is a column list, not a function call
            if name?(tok)
              name, j = read_name(i)
              record(name)
              @state = :after_table
              return j
            end
          when :table
            return i + 1 if word?(tok, "LATERAL", "ONLY")

            if punct?(tok, "(")
              # A subquery, or a parenthesized join scanned as a table list
              inner = word?(@tokens[i + 1], "SELECT", "WITH", "VALUES") ? nil : :table
              @stack << Frame.new(:query, :after_table)
              @state = inner
              return i + 1
            end

            if name?(tok)
              name, j = read_name(i)
              if punct?(@tokens[j], "(") # function in FROM, e.g. generate_series(...)
                @stack << Frame.new(:expr, :after_table)
                @state = nil
                return j + 1
              end

              record(name)
              @state = :after_table
              return j
            end
          when :after_table
            return transition(i, :alias) if word?(tok, "AS")
            return transition(i, :table) if punct?(tok, ",")
            return i + 1 if name?(tok) # bare alias

            if punct?(tok, "(") # column list: INSERT INTO t (a, b) or AS v(a, b)
              @stack << Frame.new(:expr, :after_table)
              @state = nil
              return i + 1
            end
          when :alias
            return transition(i, :after_table) if tok.type == :ident || tok.type == :word
          when :cte_name
            if tok.type == :ident || tok.type == :word
              @pending_cte = tok.value.downcase
              return transition(i, :cte_as)
            end
          when :cte_as
            if punct?(tok, "(") # column list
              @stack << Frame.new(:expr, :cte_as)
              @state = nil
              return i + 1
            end
            return transition(i, :cte_body) if word?(tok, "AS")
          when :cte_body
            return i + 1 if word?(tok, "NOT", "MATERIALIZED")

            if punct?(tok, "(")
              @ctes << @pending_cte if @recursive
              @stack << Frame.new(:query, :cte_next, @pending_cte)
              @state = nil
              return i + 1
            end
          when :cte_next
            return transition(i, :cte_name) if punct?(tok, ",")
          end

          @state = nil
          scan(i)
        end

        def scan(i)
          tok = @tokens[i]
          nxt = @tokens[i + 1]

          if punct?(tok, "(")
            kind = word?(nxt, "SELECT", "WITH") ? :query : :expr
            @stack << Frame.new(kind)
          elsif punct?(tok, ")")
            frame = @stack.pop
            @ctes << frame.cte if frame&.cte
            @state = frame&.resume
          elsif @stack.last&.kind == :expr
            # no tables in expressions, only in their subqueries
          elsif word?(tok, "WITH")
            @recursive = word?(nxt, "RECURSIVE")
            @state = :cte_name
            return i + 2 if @recursive
          elsif word?(tok, "FROM")
            @state = :table unless distinct_from?(i)
          elsif word?(tok, "INTO")
            @state = :into
          elsif word?(tok, "JOIN", "STRAIGHT_JOIN")
            @state = :table
          elsif word?(tok, "UPDATE")
            # not FOR UPDATE, DO UPDATE, ON DUPLICATE KEY UPDATE
            @state = :table unless i > 0 && word?(@tokens[i - 1], "FOR", "DO", "KEY")
          elsif word?(tok, "USING")
            # DELETE ... USING t, not JOIN ... USING (col)
            @state = :table unless punct?(nxt, "(")
          end

          i + 1
        end

        def transition(i, state)
          @state = state
          i + 1
        end

        # IS [NOT] DISTINCT FROM
        def distinct_from?(i)
          i >= 2 && word?(@tokens[i - 1], "DISTINCT") && word?(@tokens[i - 2], "IS", "NOT")
        end

        # schema.table, as written
        def read_name(i)
          name = @tokens[i].value
          j = i + 1
          while punct?(@tokens[j], ".") && %i[ident word].include?(@tokens[j + 1]&.type)
            name = "#{name}.#{@tokens[j + 1].value}"
            j += 2
          end
          [name, j]
        end

        def record(name)
          return if @ctes.include?(name.downcase) && !name.include?(".")
          return if name.empty?

          @found << name unless @found.include?(name)
        end

      end
      private_constant :Lexicon, :TableWalker, :Token
    end
  end
end
