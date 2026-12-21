require "diff/lcs"
require "fileutils"

module RSpec
  module Query
    # match_query_snapshot. See RSpec::Matchers#match_query_snapshot.
    #
    # A snapshot is a file of fingerprints, one query per line, in order, each
    # INSERT's columns left out.
    class SnapshotMatcher
      include RSpec::Matchers::Composable

      UPDATE = "UPDATE_QUERY_SNAPSHOTS"
      # the longest file name Linux and macOS both allow
      MAX_BYTES = 255
      # snapshot path => the id of the example that wrote it this run
      CLAIMS = {}

      # Where snapshots live: spec/query_snapshots under the project root.
      def self.dir = Pathname(Capture::ROOT).join("spec", "query_snapshots")

      # Set, and not "0" or "false", as CI tools and jest read CI.
      def self.env?(name) = !["", "0", "false"].include?(ENV[name].to_s)

      # Composed (NFC), since Linux tells é from e + accent and macOS doesn't.
      # Last, as downcase can decompose.
      def self.slug(text)
        text.to_s.unicode_normalize(:nfc).downcase.gsub(/[^[:alnum:]]+/, "_").delete_prefix("_").delete_suffix("_").unicode_normalize(:nfc)
      end

      def initialize(name = nil)
        @name = name
      end

      def matches?(block)
        QueryMatcher.require_block!(block, "match_query_snapshot", "to match_query_snapshot")
        claim!
        @queries = RSpec::Query.capture(&block)
        databases = Formatter.several_databases?
        @actual = @queries.map { |query| Formatter.with_database(SQL.elide_insert_columns(query.fingerprint), query, databases) }
        @expected = path.read(encoding: Encoding::UTF_8).lines(chomp: true) if path.exist?
        return true if @actual == @expected
        return false unless write?

        path.dirname.mkpath
        path.write(@actual.map { |line| "#{line}\n" }.join)
        # through the reporter, not puts, so json output stays parseable
        RSpec.configuration.reporter.message("#{@expected ? "Updated" : "Wrote"} query snapshot #{display_path}")
        true
      end

      def does_not_match?(_block)
        raise ArgumentError, "match_query_snapshot can't be used with not_to; a snapshot already fails on any change. " \
                             "To forbid a query, use `not_to query(...)`"
      end

      def supports_block_expectations? = true
      # true, so require_block! refuses a value instead of RSpec's deprecation warning
      def supports_value_expectations? = true

      def description = "match the query snapshot #{display_path}"

      def failure_message
        head = "expected block to #{description}"
        if @expected.nil?
          return "#{head}, but it doesn't exist\n#{Formatter.list(@queries)}\n" \
                 "To record it, run the spec with #{UPDATE}=1, or outside CI, and commit the file."
        end

        changes = Diff::LCS.sdiff(@expected, @actual)
        added = changes.select { |change| %w[+ !].include?(change.action) }.map { |change| @queries[change.new_position] }
        [
          head,
          *changes.flat_map { |change| diff_lines(change) },
          ("Queries added:\n#{Formatter.list(added, marked: added)}" if added.any?),
          "To accept the change, rerun the spec with #{UPDATE}=1 and commit the file.",
        ].compact.join("\n")
      end

      private

      def example
        RSpec.current_example || raise(ArgumentError, "match_query_snapshot runs inside an example")
      end

      def slug(text) = self.class.slug(text)

      # dir/<spec path under spec/, minus _spec.rb>/<name or example description>.txt
      def path
        @path ||= begin
          spec = File.realpath(example.file_path, Capture::LAUNCH_DIR).delete_prefix("#{Capture::ROOT}/")
          spec = spec.delete_prefix("spec/").delete_suffix(".rb").delete_suffix("_spec")
          self.class.dir.join(spec.delete_prefix("/"), file_name)
        end
      end

      def file_name
        text = (@name || example.full_description).to_s
        hint = "name it, as in `match_query_snapshot(\"short_name\")`"
        slug = slug(text)
        raise ArgumentError, "#{text.inspect} has no letters or digits to name a query snapshot with; #{hint}" if slug.empty?

        name = "#{slug}.txt"
        return name if name.bytesize <= MAX_BYTES

        source = @name ? "this name" : "the example's description"
        raise ArgumentError, "#{source} makes a #{name.bytesize}-byte query snapshot file name, over the #{MAX_BYTES} a file system allows; #{hint}"
      end

      def display_path = path.to_s.delete_prefix("#{Capture::ROOT}/")

      # Two snapshots sharing a file would overwrite each other.
      def claim!
        owner = CLAIMS[path.to_s]
        if owner == example.id
          raise ArgumentError, "this example already has a query snapshot named #{(@name || example.full_description).to_s.inspect}; " \
                               "give each one its own name, as in `match_query_snapshot(#{"#{slug(@name || "snapshot")}_2".inspect})`"
        end
        if owner
          raise ArgumentError, "#{display_path} is already the query snapshot of #{owner}; " \
                               "give one of them its own name, as in `match_query_snapshot(#{"#{slug(@name || "snapshot")}_2".inspect})`"
        end

        CLAIMS[path.to_s] = example.id
      end

      # On request, or a new snapshot outside CI, as jest does.
      def write? = self.class.env?(UPDATE) || (@expected.nil? && !self.class.env?("CI"))

      # The whole file, as a diff: "-" in the snapshot, "+" made now.
      def diff_lines(change)
        case change.action
        when "=" then [" #{change.old_element}"]
        when "-" then ["-#{change.old_element}"]
        when "+" then ["+#{change.new_element}"]
        else ["-#{change.old_element}", "+#{change.new_element}"]
        end
      end
    end
  end
end

RSpec.configure do |config|
  # A retried example claims its snapshots again.
  config.before do |example|
    RSpec::Query::SnapshotMatcher::CLAIMS.delete_if { |_, id| id == example.id }
  end
end
