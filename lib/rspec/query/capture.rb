module RSpec
  module Query
    # Runs a block and returns the Queries it made. Implemented by lane B.
    module Capture
      module_function

      def call
        raise NotImplementedError
      end
    end
  end
end
