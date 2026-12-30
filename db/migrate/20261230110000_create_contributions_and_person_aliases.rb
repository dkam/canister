# Says how someone took part in a video, which the plain join table had no room for, and
# gives each of a person's other names a row. Everyone keeps their videos and names.
class CreateContributionsAndPersonAliases < ActiveRecord::Migration[8.1]
  class OldLink < ActiveRecord::Base
    self.table_name = "people_videos"
  end

  class OldPerson < ActiveRecord::Base
    self.table_name = "people"
  end

  class NewContribution < ActiveRecord::Base
    self.table_name = "contributions"
  end

  class NewAlias < ActiveRecord::Base
    self.table_name = "person_aliases"
  end

  def up
    create_table :contributions, id: :uuid do |t|
      t.references :person, type: :uuid, null: false, foreign_key: true
      t.references :video, type: :uuid, null: false, foreign_key: {to_table: :media_items}, index: false
      t.string :kind
      t.timestamps
    end
    add_index :contributions, [:video_id, :person_id, :kind], unique: true
    # An index takes any number of nulls for different, so those need one of their own
    add_index :contributions, [:video_id, :person_id], unique: true, where: "kind IS NULL",
      name: "index_contributions_without_a_kind"

    create_table :person_aliases, id: :uuid do |t|
      t.references :person, type: :uuid, null: false, foreign_key: true, index: false
      t.string :name, null: false
      t.timestamps
    end
    add_index :person_aliases, [:person_id, :name], unique: true
    add_index :person_aliases, :name

    add_column :people, :note, :string

    copy_links
    copy_aliases

    drop_table :people_videos
    remove_column :people, :aliases
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end

  private

  # The old table had no foreign keys, so it can hold links to what's gone, and repeats
  def copy_links
    links = OldLink.where("person_id IN (SELECT id FROM people) AND video_id IN (SELECT id FROM media_items)")
      .distinct.pluck(:person_id, :video_id)
    insert(NewContribution, links.map { |person_id, video_id| {person_id: person_id, video_id: video_id} })
  end

  # They were one line of text, with commas between the names
  def copy_aliases
    rows = OldPerson.where.not(aliases: [nil, ""]).pluck(:id, :aliases).flat_map do |id, text|
      text.split(/[,;\n]/).map(&:squish).compact_blank.uniq.map { |name| {person_id: id, name: name} }
    end
    insert(NewAlias, rows)
  end

  def insert(model, rows)
    now = Time.current
    rows.each_slice(500) do |slice|
      model.insert_all!(slice.map { |row| row.merge(id: ActiveRecord::Type::Uuid.generate, created_at: now, updated_at: now) })
    end
  end
end
