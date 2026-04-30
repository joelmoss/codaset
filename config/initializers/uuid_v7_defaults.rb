# frozen_string_literal: true

# Project convention: every primary key is UUID v7. This initializer wires that
# convention into ActiveRecord migrations so individual calls don't have to
# repeat `id: :uuid, default: -> { "uuidv7()" }` or `type: :uuid`.
#
#   create_table :things             # uuid PK, defaults to uuidv7()
#   create_table :things, id: false  # no PK (e.g. join table)
#   add_reference :things, :user     # uuid FK
#   t.references :user               # uuid FK (inside create_table / change_table)
#
# To opt out of the uuid default, pass `id:`, `type:`, or `default:` explicitly.

module UuidV7Defaults
  UUID_V7 = -> { 'uuidv7()' }

  module SchemaStatements
    def create_table(table_name, **options, &block)
      options[:id] = :uuid unless options.key?(:id)
      options[:default] = UuidV7Defaults::UUID_V7 if options[:id] == :uuid && !options.key?(:default)
      super
    end

    def add_reference(table_name, ref_name, **options)
      options[:type] = :uuid unless options.key?(:type)
      super
    end

    def add_belongs_to(table_name, ref_name, **options)
      options[:type] = :uuid unless options.key?(:type)
      super
    end
  end

  module TableReferences
    def references(*args, **options)
      options[:type] = :uuid unless options.key?(:type)
      super
    end

    def belongs_to(*args, **options)
      options[:type] = :uuid unless options.key?(:type)
      super
    end
  end
end

ActiveSupport.on_load(:active_record) do
  ActiveRecord::ConnectionAdapters::SchemaStatements.prepend(UuidV7Defaults::SchemaStatements)
  ActiveRecord::ConnectionAdapters::TableDefinition.prepend(UuidV7Defaults::TableReferences)
  ActiveRecord::ConnectionAdapters::Table.prepend(UuidV7Defaults::TableReferences)
end
