class AddKindSourceAndGroupMembershipsToPeople < ActiveRecord::Migration[8.1]
  def change
    add_column :people, :kind, :string, default: "person", null: false
    add_column :people, :source, :string, default: "manual", null: false
    add_index :people, :kind

    create_table :group_memberships, id: false do |t|
      t.uuid :group_id, null: false
      t.uuid :member_id, null: false
    end
    add_index :group_memberships, :group_id
    add_index :group_memberships, :member_id
    add_index :group_memberships, [:group_id, :member_id], unique: true
  end
end
