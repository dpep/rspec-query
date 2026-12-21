require "did_you_mean"

module RSpec
  module Query
    # Refuses table names that can't match a query, so `not_to query(:order)`
    # doesn't pass on a typo.
    module TableNames
      SQL_ONLY = /[\s()*]|\A(?:SELECT|INSERT|UPDATE|DELETE|TRUNCATE|MERGE|REPLACE|CREATE|ALTER|DROP)\z/i

      # SpellChecker alone takes order_items or orders_v2 for orders
      MAX_EDITS = 2

      @known = Set.new

      module_function

      # Strings that are SQL rather than a name.
      def refuse_sql!(name)
        return unless name.match?(SQL_ONLY)

        # escape also escapes spaces, which only matters under /x
        pattern = Regexp.new(Regexp.escape(name).gsub("\\ ", " "))
        raise ArgumentError, "#{name.inspect} isn't a table name; to match SQL, use a Regexp, #{pattern.inspect}, " \
                             "or `.matching(#{name.inspect})`"
      end

      # Names no query touched, that are no table but close to one. A model's
      # table needs no check, and a schema-qualified name is never refused.
      def refuse_typos!(targets, queries)
        targets.each do |target|
          next unless target.is_a?(Table) && target.databases.nil?
          next if target.name.include?(".") || queries.any? { |query| query.touches?(target) }

          table = near_miss(target.name)
          next unless table

          raise ArgumentError, "there's no #{target.name.inspect} table; did you mean #{table.to_sym.inspect}? " \
                               "To target #{target.name.inspect} anyway, use a Regexp: #{/\b#{Regexp.escape(target.name)}\b/.inspect}"
        end
      end

      # The table a name is a typo of. nil when it's a table, is close to none,
      # or the tables can't be listed.
      def near_miss(name)
        return if @known.include?(name)

        pools = ActiveRecord::Base.connection_handler.connection_pool_list(ActiveRecord.writing_role)
        return unless every_database?(pools) && pools.all? { |pool| reusable?(pool) }

        Capture.uncounted do
          lists = pools.map { |pool| pool.with_connection { |connection| connection.data_sources if connection.active? } }
          tables = lists.compact.flatten
          @known.merge(tables)
          next if tables.include?(name) || lists.include?(nil)

          table = closest(name, tables)
          table unless table.nil? || other_schema?(name, pools)
        end
      rescue ActiveRecord::ActiveRecordError
        # an aborted transaction, or a connection just lost: the name goes unchecked
      end

      # Whether each configured database has a pool: its abstract class may not
      # have autoloaded, and the name could be a table there.
      def every_database?(pools)
        configured = pools.map { |pool| pool.db_config.env_name }.uniq.flat_map do |env_name|
          ActiveRecord::Base.configurations.configs_for(env_name:).map(&:name)
        end
        (configured - pools.map { |pool| pool.db_config.name }).empty?
      end

      # Whether with_connection would reuse a connection rather than open one or
      # wait for one. Fixtures' pinned connection has no lease after a request.
      def reusable?(pool)
        pool.active_connection? || pool.connections.any? do |connection|
          !connection.in_use? || (connection.respond_to?(:pinned) && connection.pinned)
        end
      end

      def closest(name, tables)
        inflected = name.tableize
        return inflected if tables.include?(inflected)

        DidYouMean::SpellChecker.new(dictionary: tables).correct(name)
          .find { |table| DidYouMean::Levenshtein.distance(table, name) <= MAX_EDITS }
      end

      # data_sources lists the search path; a bare target matches any schema's table.
      def other_schema?(name, pools)
        pools.any? do |pool|
          pool.with_connection do |connection|
            connection.respond_to?(:schema_names) && connection.schema_names.any? { |schema| connection.data_source_exists?("#{schema}.#{name}") }
          end
        end
      end

      private_class_method :near_miss, :every_database?, :reusable?, :closest, :other_schema?
    end
  end
end
