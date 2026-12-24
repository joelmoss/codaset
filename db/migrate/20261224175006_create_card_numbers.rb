# frozen_string_literal: true

# A short code for each project and a number for each card in one, such as CODA-12. Neither table
# points at `projects` with a foreign key: codes and numbers outlive a deleted project, and a number
# outlives its deleted card, so that none is ever used again.
class CreateCardNumbers < ActiveRecord::Migration[8.1]
  def up
    add_column :projects, :code, :string
    create_table :project_codes, id: :uuid do |t|
      t.references :organisation, type: :uuid, null: false, index: false,
                                  foreign_key: { on_delete: :cascade }
      t.uuid :project_id, null: false, index: true
      t.string :code, null: false
      t.timestamps
      t.index %i[organisation_id code], unique: true
    end
    create_table :card_numbers, id: :uuid do |t|
      t.uuid :project_id, null: false
      t.references :card, type: :uuid, foreign_key: { on_delete: :nullify }
      t.integer :number, null: false
      t.boolean :current, null: false, default: true
      t.timestamps
      t.index %i[project_id number], unique: true
      t.index %i[project_id card_id], unique: true
      t.index :card_id, unique: true, where: 'current', name: 'index_card_numbers_on_current_card'
    end

    give_codes
    execute <<~SQL.squish
      INSERT INTO card_numbers (project_id, card_id, number, created_at, updated_at)
      SELECT project_id, id, row_number() OVER (PARTITION BY project_id ORDER BY created_at, id),
             now(), now()
      FROM cards WHERE project_id IS NOT NULL
    SQL
    change_column_null :projects, :code, false
  end

  def down
    drop_table :card_numbers
    drop_table :project_codes
    remove_column :projects, :code
  end

  private

    # As ProjectCode.suggest was when this was written.
    def give_codes
      taken = Hash.new { |all, organisation| all[organisation] = ['SC'] }
      select_rows('SELECT id, organisation_id, name FROM projects ORDER BY created_at, id')
        .each do |id, organisation, name|
          code = free_code(name.to_s, taken[organisation])
          taken[organisation] << code
          execute "UPDATE projects SET code = #{quote(code)} WHERE id = #{quote(id)}"
          execute <<~SQL.squish
            INSERT INTO project_codes (organisation_id, project_id, code, created_at, updated_at)
            VALUES (#{quote(organisation)}, #{quote(id)}, #{quote(code)}, now(), now())
          SQL
        end
    end

    def free_code(name, taken)
      words = I18n.transliterate(name).upcase.scan(/[A-Z0-9]+/)
      base = words.many? ? words.map(&:first).join : words.first.to_s.first(4)
      base = base.sub(/\A\d+/, '').first(6)
      base = 'PROJ' if base.size < 2
      (1..).lazy.map { it == 1 ? base : "#{base.first(6 - it.to_s.size)}#{it}" }
           .find { taken.exclude?(it) }
    end
end
