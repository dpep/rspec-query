require "strscan"

module RSpec
  module Query
    # SQL analysis over one tokenizer, shared by sqlite, postgres and mysql.
    # Total: never raises; unknown input yields [] / :other.
    module SQL
      Token = Struct.new(:type, :value, :raw, :space)
      Reading = Struct.new(:tokens, :comments, :open_quote, :open_comment)

      OPERATIONS = {
        "SELECT" => :select,
        "INSERT" => :insert,
        "UPDATE" => :update,
        "DELETE" => :delete,
        "TRUNCATE" => :delete,
        "TABLE" => :select, # postgres TABLE t
      }.freeze

      # Unquoted words that can't be a table name or alias.
      KEYWORDS = %w[
        AND AS CROSS DEFAULT DELETE EXCEPT FETCH FOR FORCE FROM FULL GROUP HAVING
        IGNORE INNER INSERT INTERSECT INTO JOIN LATERAL LEFT LIMIT LOCK NATURAL
        NOT OF OFFSET ON OR ORDER OUTER PARTITION REFERENCES RETURNING RIGHT SELECT
        SET STRAIGHT_JOIN TABLE TABLESAMPLE UNION UPDATE USE USING VALUES WHEN WHERE
        WINDOW WITH
      ].to_set.freeze

      LITERALS = %i[string number placeholder].freeze

      # Words skipped before the name in a :target, :named or :ref position,
      # when a name or another of them follows
      SKIP = {
        target: %w[ONLY IGNORE LOW_PRIORITY TEMP TEMPORARY UNLOGGED TABLE],
        named: %w[TABLE ONLY IF NOT EXISTS],
        ref: [],
      }.freeze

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
        walk(sql).first
      end

      # The tables a statement writes: INSERT/MERGE INTO, UPDATE (its table, or
      # in mysql's multi-table form the tables its SET targets name, or every
      # table before SET when a target is unqualified), DELETE (the FROM list,
      # or mysql's names before FROM) and
      # TRUNCATE targets, including writes inside CTEs. Tables only read in a
      # subquery, join or USING are left out.
      def write_tables(sql)
        walk(sql).last
      end

      # A table any reading finds is reported.
      def walk(sql)
        walks = readings(sql).map { |reading| TableWalker.new(reading.tokens).call }
        walks.transpose.map { |lists| lists.flatten.uniq }
      end
      private_class_method :walk

      # Whether backslashes escape quotes depends on the database: mysql yes,
      # postgres and sqlite no. SQL with a backslash is read the default way
      # (escapes after a backtick identifier) and with escapes throughout. A
      # reading that leaves a quote open is dropped: no database runs that.
      # tables, write_tables and strip_comments all read the SQL this way.
      def readings(sql)
        sql = normalize(sql)
        return [lex(sql)] unless sql.include?("\\")

        all = [nil, true].map { |backslashes| lex(sql, backslashes:) }
        closed = all.reject(&:open_quote)
        closed.empty? ? all : closed
      end
      private_class_method :readings

      # Postgres nests block comments, sqlite and mysql don't: they nest
      # unless nesting leaves a comment or quote open.
      def lex(sql, backslashes: nil)
        sql = normalize(sql)
        nested = tokenize(sql, backslashes:, nesting: true)
        return nested unless nested.open_comment || nested.open_quote

        tokenize(sql, backslashes:, nesting: false)
      end
      private_class_method :lex

      # :select, :insert, :update, :delete, or :other
      def operation(sql)
        tokens = lex(sql).tokens.drop_while { |t| punct?(t, "(") }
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
        tokens = lex(sql).tokens
        out = [] # [text, space before]
        open = [] # per open paren: [its index in out, only ? and , so far, has a ?]
        sign_space = nil # the space before a dropped minus sign

        tokens.each_with_index do |t, i|
          if sign?(tokens, i)
            sign_space = t.space
            next
          end

          text = LITERALS.include?(t.type) || word?(t, "TRUE", "FALSE") ? "?" : t.raw
          space = sign_space.nil? ? t.space : sign_space
          sign_space = nil

          if text == "("
            open << [out.size, true, false]
            out << [text, space]
            next
          end

          if text == ")" && (frame = open.pop)
            start, list, value = frame
            if list && value
              text, space = "(?)", out[start][1]
              out.slice!(start..)
            end
          end
          out << [text, space]

          next unless (parent = open.last)

          parent[1] &&= ["?", "(?)", ","].include?(text)
          parent[2] ||= text == "?"
        end

        join(squash_values(out))
      end

      # A minus that touches the number or placeholder after it, and not the
      # value before it, is that literal's sign.
      def sign?(tokens, i)
        t = tokens[i]
        nxt = tokens[i + 1]
        return false unless t.type == :punct && t.value == "-" && nxt && !nxt.space
        return false unless %i[number placeholder].include?(nxt.type)

        prev = tokens[i - 1] if i > 0
        t.space || prev.nil? || (prev.type == :punct && !%w[) \]].include?(prev.value))
      end
      private_class_method :sign?

      # VALUES (?), (?), (?) => VALUES (?)
      def squash_values(out)
        result = []
        i = 0
        while i < out.size
          result << out[i]
          i += 1
          next unless result.last.first.casecmp?("VALUES") && out[i]&.first == "(?)"

          result << out[i]
          i += 1
          i += 2 while out[i]&.first == "," && out[i + 1]&.first == "(?)"
        end
        result
      end
      private_class_method :squash_values

      # A fingerprint with each INSERT's column list as (...), its rows as one
      # (?) and no RETURNING, so a new column in the table doesn't change it. A
      # row with a subquery is kept: it reads other tables.
      def elide_insert(fingerprint)
        tokens = lex(fingerprint).tokens
        tokens = drop_returning(tokens) if operation(fingerprint) == :insert
        out = [] # [text, space before]
        i = 0
        while (t = tokens[i])
          open = word?(t, "INTO") ? insert_columns(tokens, i) : nil
          close = open && closing_paren(tokens, open)
          unless close
            out << [t.raw, t.space]
            i += 1
            next
          end

          out.concat(tokens[i...open].map { |token| [token.raw, token.space] }, [["(...)", tokens[open].space]])
          i = close + 1
          # postgres: OVERRIDING SYSTEM VALUE
          values = word?(tokens[i], "OVERRIDING") ? i + 3 : i
          next unless word?(tokens[values], "VALUES")

          out.concat(tokens[i..values].map { |token| [token.raw, token.space] })
          i, rows = elided_rows(tokens, values + 1)
          out << [rows, true] unless rows.empty?
        end

        join(out)
      end

      # Without the statement's own RETURNING clause, which runs to its end. One
      # in a CTE stays: the statement reads it.
      def drop_returning(tokens)
        depth = 0
        dropping = false
        tokens.reject do |t|
          depth += 1 if punct?(t, "(")
          depth -= 1 if punct?(t, ")")
          dropping = false if punct?(t, ";")
          dropping ||= depth.zero? && word?(t, "RETURNING")
        end
      end
      private_class_method :drop_returning

      # The index of the paren opening INTO's column list, if it has one: after
      # the table and any alias, and not around a query or empty.
      def insert_columns(tokens, into)
        i = into + 1
        i += 1 while name?(tokens[i]) || punct?(tokens[i], ".") || word?(tokens[i], "AS")
        i if i > into + 1 && punct?(tokens[i], "(") && name?(tokens[i + 1])
      end
      private_class_method :insert_columns

      # The rows from token i on, alike ones once, and the index after them.
      def elided_rows(tokens, i)
        rows = []
        while punct?(tokens[i], "(") && (close = closing_paren(tokens, i))
          row = tokens[i..close]
          rows << (row.any? { |t| word?(t, "SELECT") } ? join(row.map { |t| [t.raw, t.space] }) : "(?)")
          i = close + 1
          break unless punct?(tokens[i], ",")

          i += 1
        end
        [i, rows.uniq.join(", ")]
      end
      private_class_method :elided_rows

      def closing_paren(tokens, open)
        depth = 0
        (open...tokens.size).find do |i|
          depth += 1 if punct?(tokens[i], "(")
          depth -= 1 if punct?(tokens[i], ")")
          depth.zero?
        end
      end
      private_class_method :closing_paren

      # [text, space before] pairs as one line
      def join(parts)
        parts.each_with_index.map { |(text, space), i| i > 0 && space ? " #{text}" : text }.join
      end
      private_class_method :join

      # The SQL with comments removed and string literals left as they are.
      # A comment is removed only when every reading sees it.
      def strip_comments(sql)
        sql = normalize(sql)
        comments = readings(sql).map(&:comments).reduce(:&)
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

      # backslashes: whether \' escapes a quote. By default, once a backtick
      # identifier appears: AR's mysql adapters quote names with backticks
      # and escape strings with backslashes; postgres and sqlite do neither.
      # nesting: whether /* inside a block comment opens a nested one.
      # Returns a Reading: the tokens, the [start, end] byte range of each
      # comment, and whether the SQL ended inside a quote or block comment.
      def tokenize(sql, backslashes:, nesting:)
        s = StringScanner.new(sql)
        reading = Reading.new([], [], false, false)
        tokens = reading.tokens
        space = false

        until s.eos?
          next space = true if s.skip(/\s+/)

          start = s.pos
          if s.skip(%r{--[^\n]*})
            reading.comments << [start, s.pos]
            next space = true
          end

          if s.skip(%r{/\*})
            depth = 1
            if nesting
              depth += s.matched == "/*" ? 1 : -1 while depth.positive? && s.skip_until(%r{/\*|\*/})
            elsif s.skip_until(%r{\*/})
              depth = 0
            end
            unless depth.zero?
              reading.open_comment = true
              s.terminate
            end
            reading.comments << [start, s.pos]
            next space = true
          end

          type, value =
            if (prefix = s.scan(/[EeNnXxBb]?'/))
              escapes = backslashes || prefix.start_with?("E", "e")
              s.skip(escapes ? /(?>[^'\\]+|''|\\.)*/m : /(?>[^']+|'')*/m)
              unless s.skip(/'/)
                reading.open_quote = true
                s.terminate
              end
              [:string]
            elsif (tag = s.scan(/\$(?:[[:alpha:]_][[:word:]]*)?\$/)) # postgres $tag$...$tag$
              unless s.skip_until(/#{Regexp.escape(tag)}/)
                reading.open_quote = true
                s.terminate
              end
              [:string]
            elsif s.scan(/"((?:[^"]|"")*)("?)/)
              reading.open_quote = true if s[2].empty?
              [:ident, s[1].gsub('""', '"')]
            elsif s.scan(/`((?:[^`]|``)*)(`?)/)
              reading.open_quote = true if s[2].empty?
              backslashes = true if backslashes.nil?
              [:ident, s[1].gsub("``", "`")]
            elsif !subscript?(tokens.last) && s.scan(/\[([[:alpha:]_][^\]]*)\]/)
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

        reading
      end
      private_class_method :tokenize

      # [ after a value is a subscript or ARRAY[...], not a [name]
      def subscript?(prev)
        return false unless prev
        return !KEYWORDS.include?(prev.value.upcase) if prev.type == :word

        prev.type != :punct || prev.value == ")" || prev.value == "]"
      end
      private_class_method :subscript?

      # Walks the tokens with a paren stack. Each open paren is a :query
      # (subquery or CTE body, scanned normally), a :list (a parenthesized
      # join, scanned normally) or an :expr (function args, lists; FROM
      # inside is EXTRACT/TRIM/SUBSTRING syntax, not a table).
      class TableWalker
        include Lexicon

        Frame = Struct.new(:kind, :resume, :cte)

        def initialize(tokens)
          @tokens = tokens
          @found = []
          @seen = Set.new
          @ctes = [] # [name, depth of its WITH]
          @stack = []
          @state = nil
          @recursive = false
          @pending_cte = nil
          # the write in progress: the frame depth it's at, and whether it
          # runs until SET (UPDATE) or until its table list ends
          @write = nil
          @written = []
          @delete_names = [] # mysql DELETE t1, t2 FROM ...: [table or alias, query level]
          @assign = nil # mysql multi-table UPDATE's SET list: the tables, and the targets' qualifiers
          @aliases = {} # [query level, alias] => table
          @last = nil
        end

        # [tables, written tables]
        def call
          i = 0
          i = step(i) while i < @tokens.size
          finish_assign
          written = @written + @delete_names.map { |n, lvl| @aliases.fetch([lvl, n.downcase], n) }
          [@found, written.uniq]
        end

        private

        # Handles the token at i and returns the index of the next one.
        def step(i)
          tok = @tokens[i]

          case @state
          when :target, :named, :ref
            # A write target (never a CTE), a name after TABLE or an index's
            # ON, or after REFERENCES (a single name). No function call
            # follows, so INTO t (cols) is a column list.
            return i + 2 if @state == :target && word?(tok, "OR") # sqlite UPDATE OR IGNORE
            return table_paren(i) if @state == :target && punct?(tok, "(") # mysql UPDATE (a JOIN b)

            skip = SKIP.fetch(@state)
            return i + 1 if word?(tok, *skip) && (name?(@tokens[i + 1]) || word?(@tokens[i + 1], *skip))

            if name?(tok)
              name, j = read_name(i)
              record(name, cte: @state != :target)
              @state = @state == :ref ? nil : :after_table
              return j
            end
          when :assign
            # a SET target: t.col names t, a bare col could be any table
            if name?(tok)
              name, j = read_name(i)
              name.include?(".") ? @assign[:qualifiers] << name.rpartition(".").first : @assign[:unqualified] = true
              @state = nil
              return j
            end
            @assign[:unqualified] = true
          when :index
            # [UNIQUE] INDEX [CONCURRENTLY] [IF NOT EXISTS] [name] ON t
            return transition(i, :named) if word?(tok, "ON")
            return i + 1 if name?(tok) || word?(tok, "NOT")
          when :delete
            return i + 1 if word?(tok, "LOW_PRIORITY", "QUICK", "IGNORE") || punct?(tok, ",")

            if word?(tok, "FROM")
              return transition(i, :target) if @delete_names.empty?

              @write = nil
              return transition(i, :table)
            end

            if name?(tok)
              name, j = read_name(i)
              @delete_names << [name, level]
              return j
            end
          when :table
            return i + 1 if word?(tok, "LATERAL", "ONLY")
            return i + 2 if word?(tok, "ROWS") && word?(@tokens[i + 1], "FROM") # ROWS FROM (f(), g())

            return table_paren(i) if punct?(tok, "(")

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
          when :after_table, :after_alias
            return transition(i, :alias) if @state == :after_table && word?(tok, "AS")
            return alias!(i) if @state == :after_table && name?(tok) # bare alias
            return transition(i, :table) if punct?(tok, ",")

            if punct?(tok, "(") # column list: INSERT INTO t (a, b) or AS v(a, b)
              @stack << Frame.new(:expr, :after_table)
              @state = nil
              return i + 1
            end
          when :alias
            return alias!(i) if name?(tok)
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
              @ctes << [@pending_cte, @stack.size] if @recursive
              @stack << Frame.new(:query, :cte_next, @pending_cte)
              @state = nil
              return i + 1
            end
          when :cte_next
            return transition(i, :cte_name) if punct?(tok, ",")
          end

          @state = nil
          @write = nil if @write && !@write[:until_set] # its table list ended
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
            @ctes << [frame.cte, @stack.size] if frame&.cte
            @ctes.reject! { |_, depth| depth > @stack.size } # out of their WITH's scope
            @state = frame&.resume
            finish_assign if @assign && @stack.size < @assign[:depth]
          elsif punct?(tok, ";")
            @ctes.reject! { |_, depth| depth >= @stack.size }
            finish_assign
          elsif @assign && @assign[:depth] == @stack.size && punct?(tok, ",")
            @state = :assign
          elsif @assign && @assign[:depth] == @stack.size && word?(tok, "WHERE", "FROM", "ORDER", "LIMIT", "RETURNING")
            finish_assign
          elsif word?(tok, "REFERENCES") # also in CREATE TABLE's column list
            @state = :ref
          elsif @stack.last&.kind == :expr
            # no tables in expressions, only in their subqueries
          elsif word?(tok, "WITH")
            @recursive = word?(nxt, "RECURSIVE")
            @state = :cte_name
            return i + 2 if @recursive
          elsif word?(tok, "FROM")
            @state = :table unless distinct_from?(i)
          elsif word?(tok, "INTO")
            start_write(:target)
          elsif word?(tok, "JOIN", "STRAIGHT_JOIN")
            @state = :table
          elsif word?(tok, "UPDATE")
            # not FOR UPDATE, DO UPDATE, ON DUPLICATE KEY UPDATE, ON UPDATE CASCADE
            start_write(:target, until_set: true) unless after?(i, "FOR", "DO", "KEY", "ON")
          elsif word?(tok, "DELETE")
            start_write(:delete) unless after?(i, "ON")
          elsif word?(tok, "TRUNCATE")
            start_write(:named)
          elsif word?(tok, "TABLE")
            @state = :named
          elsif word?(tok, "INDEX")
            @state = :index
          elsif word?(tok, "TO")
            @state = :ref if after?(i, "RENAME")
          elsif word?(tok, "SET")
            set_clause if @write && @write[:depth] == @stack.size
          elsif word?(tok, "USING")
            # DELETE ... USING t, not JOIN ... USING (col)
            @state = :table unless punct?(nxt, "(")
          end

          i + 1
        end

        # A subquery, or a parenthesized join scanned as a table list
        def table_paren(i)
          subquery = word?(@tokens[i + 1], "SELECT", "WITH", "VALUES")
          @stack << Frame.new(subquery ? :query : :list, :after_table)
          @state = subquery ? nil : :table
          i + 1
        end

        def start_write(state, until_set: false)
          @state = state
          @write = { depth: @stack.size, until_set:, from: @written.size }
        end

        # Ends the write. An UPDATE of several tables (mysql) writes the ones
        # its SET list names, so hold them back until that list is read.
        def set_clause
          tables = @written[@write[:from]..]
          if @write[:until_set] && tables.size > 1
            @written.slice!(@write[:from]..)
            @assign = { depth: @stack.size, level:, tables:, qualifiers: [], unqualified: false }
            @state = :assign
          end
          @write = nil
        end

        def finish_assign
          return unless @assign

          tables = @assign[:tables]
          named = @assign[:qualifiers].map { |q| @aliases.fetch([@assign[:level], q.downcase], q) }
          known = named.all? { |q| tables.any? { |t| t.casecmp?(q) } }
          narrow = known && named.any? && !@assign[:unqualified]
          @written.concat(narrow ? tables.select { |t| named.any? { |q| q.casecmp?(t) } } : tables)
          @assign = nil
        end

        def after?(i, *words)
          i > 0 && word?(@tokens[i - 1], *words)
        end

        # AS x or a bare x after a table
        def alias!(i)
          @aliases[[level, @tokens[i].value.downcase]] ||= @last if @last
          transition(i, :after_alias)
        end

        # Subqueries open; an alias names its table only at its own level.
        def level
          @stack.count { |f| f.kind == :query }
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

        # cte: false for a write target, which is always a real table
        def record(name, cte: true)
          return if name.empty?
          return if cte && !name.include?(".") && @ctes.any? { |cte_name, _| cte_name == name.downcase }

          @last = name
          @found << name if @seen.add?(name)
          @written << name if @write && @stack.drop(@write[:depth]).all? { |f| f.kind == :list }
        end

      end
      private_constant :Lexicon, :Reading, :TableWalker, :Token
    end
  end
end
