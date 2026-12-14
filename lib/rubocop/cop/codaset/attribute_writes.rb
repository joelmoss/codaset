# frozen_string_literal: true

module RuboCop
  module Cop
    module Codaset
      # Literal attribute writes shared by the controller and column-lock checks. A read, an
      # order clause or a hash in an unrelated method isn't a write.
      module AttributeWrites
        HASH_WRITES = %i[
          update update! update_columns assign_attributes attributes= new create! create
          build update_counters
        ].freeze
        SINGLE_ATTRIBUTE_WRITES = %i[
          []= write_attribute update_attribute update_attribute! update_column
          increment increment! decrement decrement! increment_counter decrement_counter
        ].freeze

        private

          def attribute_write(node, name)
            if SINGLE_ATTRIBUTE_WRITES.include?(node.method_name)
              return node if attribute_key?(node.first_argument, name)

              return
            end

            node.arguments.each do |argument|
              next if !argument.hash_type?

              pair = argument.pairs.find { attribute_key?(it.key, name) }
              return pair if pair
            end
            nil
          end

          def attribute_key?(key, name) = key&.type?(:sym, :str) && key.value.to_s == name
      end
    end
  end
end
