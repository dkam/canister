# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2027_01_02_120000) do
  create_table "active_storage_attachments", id: :uuid, force: :cascade do |t|
    t.uuid "blob_id", null: false
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.string "record_id", null: false
    t.string "record_type", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", id: :uuid, force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", id: :uuid, force: :cascade do |t|
    t.uuid "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "checksums", force: :cascade do |t|
    t.string "checksum_type", default: "opensubtitles", null: false
    t.datetime "created_at", null: false
    t.string "hash_value", null: false
    t.binary "hashable_id", null: false
    t.string "hashable_type", null: false
    t.datetime "updated_at", null: false
    t.uuid "media_file_id"
    t.index ["hash_value"], name: "index_checksums_on_hash_value"
    t.index ["hashable_type", "hashable_id", "checksum_type"], name: "index_checksums_unique", unique: true, where: "media_file_id IS NULL"
    t.index ["hashable_type", "hashable_id"], name: "index_checksums_on_hashable_type_and_hashable_id"
    t.index ["media_file_id", "checksum_type"], name: "index_checksums_unique_per_file", unique: true, where: "media_file_id IS NOT NULL"
    t.index ["media_file_id"], name: "index_checksums_on_media_file_id"
  end

  create_table "contributions", id: :uuid, force: :cascade do |t|
    t.uuid "person_id", null: false
    t.uuid "video_id", null: false
    t.string "kind"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["person_id"], name: "index_contributions_on_person_id"
    t.index ["video_id", "person_id", "kind"], name: "index_contributions_on_video_id_and_person_id_and_kind", unique: true
    t.index ["video_id", "person_id"], name: "index_contributions_without_a_kind", unique: true, where: "kind IS NULL"
  end

  create_table "devices", id: :uuid, force: :cascade do |t|
    t.uuid "user_id"
    t.string "token_digest"
    t.string "name"
    t.string "app"
    t.string "code"
    t.string "secret_digest"
    t.datetime "last_seen_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.json "settings"
    t.index ["code"], name: "index_devices_on_code", unique: true
    t.index ["secret_digest"], name: "index_devices_on_secret_digest", unique: true
    t.index ["token_digest"], name: "index_devices_on_token_digest", unique: true
    t.index ["user_id"], name: "index_devices_on_user_id"
  end

  create_table "error_reports", id: :uuid, force: :cascade do |t|
    t.string "fingerprint", null: false
    t.string "error_class", null: false
    t.text "message"
    t.string "source"
    t.string "location"
    t.json "context"
    t.uuid "media_item_id"
    t.integer "occurrences", default: 1, null: false
    t.datetime "last_seen_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["fingerprint"], name: "index_error_reports_on_fingerprint", unique: true
    t.index ["last_seen_at"], name: "index_error_reports_on_last_seen_at"
    t.index ["media_item_id"], name: "index_error_reports_on_media_item_id"
  end

  create_table "face_groups", id: :uuid, force: :cascade do |t|
    t.uuid "video_id", null: false
    t.integer "appearances", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.json "combined_from", default: [], null: false
    t.uuid "stranger_id", null: false
    t.index ["stranger_id"], name: "index_face_groups_on_stranger_id"
    t.index ["video_id"], name: "index_face_groups_on_video_id"
  end

  create_table "faces", id: :uuid, force: :cascade do |t|
    t.uuid "video_id", null: false
    t.uuid "person_id"
    t.uuid "face_group_id"
    t.integer "at_ms", null: false
    t.float "x", null: false
    t.float "y", null: false
    t.float "width", null: false
    t.float "height", null: false
    t.float "score"
    t.binary "embedding", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["face_group_id"], name: "index_faces_on_face_group_id"
    t.index ["person_id"], name: "index_faces_on_person_id"
    t.index ["video_id"], name: "index_faces_on_video_id"
  end

  create_table "file_copies", id: :uuid, force: :cascade do |t|
    t.uuid "media_item_id", null: false
    t.uuid "library_id", null: false
    t.string "path", null: false
    t.uuid "source_file_id"
    t.bigint "size"
    t.string "source_version"
    t.string "status", default: "waiting", null: false
    t.string "problem"
    t.bigint "bytes_copied", default: 0, null: false
    t.integer "failures", default: 0, null: false
    t.string "run"
    t.datetime "active_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["library_id", "path"], name: "index_file_copies_on_library_id_and_path", unique: true
    t.index ["media_item_id", "library_id"], name: "index_file_copies_on_media_item_id_and_library_id", unique: true
    t.index ["source_file_id"], name: "index_file_copies_on_source_file_id"
  end

  create_table "galleries", id: :uuid, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.uuid "ownable_id"
    t.string "ownable_type"
    t.string "path"
    t.string "title"
    t.datetime "updated_at", null: false
    t.index ["ownable_type", "ownable_id"], name: "index_galleries_on_ownable_type_and_ownable_id"
  end

  create_table "galleries_people", id: false, force: :cascade do |t|
    t.uuid "gallery_id", null: false
    t.uuid "person_id", null: false
    t.index ["gallery_id"], name: "index_galleries_people_on_gallery_id"
    t.index ["person_id"], name: "index_galleries_people_on_person_id"
  end

  create_table "group_memberships", id: false, force: :cascade do |t|
    t.uuid "group_id", null: false
    t.uuid "member_id", null: false
    t.index ["group_id", "member_id"], name: "index_group_memberships_on_group_id_and_member_id", unique: true
    t.index ["group_id"], name: "index_group_memberships_on_group_id"
    t.index ["member_id"], name: "index_group_memberships_on_member_id"
  end

  create_table "jellyfin_servers", id: :uuid, force: :cascade do |t|
    t.string "name", null: false
    t.string "url", null: false
    t.string "jellyfin_id", null: false
    t.string "device_id", null: false
    t.string "username"
    t.string "user_id"
    t.string "access_token"
    t.boolean "allows_downloads", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["jellyfin_id"], name: "index_jellyfin_servers_on_jellyfin_id", unique: true
  end

  create_table "libraries", id: :uuid, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "default_video_kind"
    t.string "kind", default: "local", null: false
    t.string "name", null: false
    t.string "password"
    t.string "path", null: false
    t.string "reachability", default: "unknown", null: false
    t.datetime "reachability_checked_at"
    t.boolean "read_only", default: false, null: false
    t.string "status", default: "active", null: false
    t.datetime "updated_at", null: false
    t.string "username"
    t.string "endpoint"
    t.string "region"
    t.boolean "scan_images", default: true, null: false
    t.uuid "clips_library_id"
    t.uuid "jellyfin_server_id"
    t.boolean "seek_previews"
    t.boolean "direct_links", default: false, null: false
    t.boolean "find_shows", default: true, null: false
    t.json "folder_kinds", default: {}, null: false
    t.datetime "jobs_paused_at"
    t.string "jobs_paused_reason"
    t.index ["clips_library_id"], name: "index_libraries_on_clips_library_id"
    t.index ["jellyfin_server_id"], name: "index_libraries_on_jellyfin_server_id"
    t.index ["path"], name: "index_libraries_on_path", unique: true
    t.index ["status"], name: "index_libraries_on_status"
  end

  create_table "mcp_connections", id: :uuid, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "client_id", null: false
    t.string "name", null: false
    t.string "code_digest"
    t.string "code_challenge"
    t.string "redirect_uri"
    t.string "token_digest"
    t.datetime "token_expires_at"
    t.string "refresh_digest"
    t.string "previous_refresh_digest"
    t.datetime "refreshed_at"
    t.datetime "last_seen_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code_digest"], name: "index_mcp_connections_on_code_digest", unique: true
    t.index ["previous_refresh_digest"], name: "index_mcp_connections_on_previous_refresh_digest", unique: true
    t.index ["refresh_digest"], name: "index_mcp_connections_on_refresh_digest", unique: true
    t.index ["token_digest"], name: "index_mcp_connections_on_token_digest", unique: true
    t.index ["user_id"], name: "index_mcp_connections_on_user_id"
  end

  create_table "media_files", id: :uuid, force: :cascade do |t|
    t.uuid "media_item_id", null: false
    t.uuid "library_id", null: false
    t.string "path", null: false
    t.string "external_id"
    t.bigint "size"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["library_id", "external_id"], name: "index_media_files_on_library_id_and_external_id", unique: true
    t.index ["library_id", "path"], name: "index_media_files_on_library_id_and_path", unique: true
    t.index ["media_item_id"], name: "index_media_files_on_media_item_id"
  end

  create_table "media_items", id: :uuid, force: :cascade do |t|
    t.string "audio_codec"
    t.integer "bitrate"
    t.datetime "created_at", null: false
    t.date "date"
    t.string "details"
    t.decimal "duration", precision: 7, scale: 2
    t.decimal "framerate", precision: 7, scale: 2
    t.integer "height"
    t.json "hls_segment_durations"
    t.uuid "library_id"
    t.string "path"
    t.integer "rating"
    t.string "size"
    t.uuid "studio_id"
    t.string "title"
    t.datetime "updated_at", null: false
    t.string "url"
    t.string "video_codec"
    t.integer "width"
    t.boolean "hls_copy_safe"
    t.string "type", default: "Video", null: false
    t.boolean "animated", default: false, null: false
    t.string "cast_check"
    t.datetime "cast_check_active_at"
    t.integer "cast_check_frames", default: 0, null: false
    t.boolean "made_from_marker", default: false, null: false
    t.string "seek_previews_build"
    t.datetime "seek_previews_asked_at"
    t.uuid "season_id"
    t.integer "episode_number"
    t.integer "last_episode_number"
    t.string "kind"
    t.boolean "kind_chosen", default: false, null: false
    t.string "source_kind"
    t.string "parsed_title"
    t.uuid "movie_id"
    t.string "movie_match"
    t.json "movie_guesses"
    t.datetime "movie_looked_at"
    t.float "picture_seconds"
    t.string "picture_version"
    t.json "tracks"
    t.boolean "episode_chosen", default: false, null: false
    t.index ["created_at", "id"], name: "index_media_items_on_created_at_and_id"
    t.index ["kind", "created_at"], name: "index_media_items_on_kind_and_created_at"
    t.index ["library_id", "path"], name: "index_media_items_on_library_id_and_path", unique: true
    t.index ["movie_id"], name: "index_media_items_on_movie_id"
    t.index ["movie_match"], name: "index_media_items_on_movie_match"
    t.index ["season_id", "episode_number"], name: "index_media_items_on_season_id_and_episode_number"
    t.index ["studio_id"], name: "index_media_items_on_studio_id"
    t.index ["type", "created_at"], name: "index_media_items_on_type_and_created_at"
  end

  create_table "movies", id: :uuid, force: :cascade do |t|
    t.string "tmdb_id", null: false
    t.string "imdb_id"
    t.string "title"
    t.string "original_title"
    t.date "date"
    t.integer "runtime"
    t.string "details"
    t.string "certificate"
    t.json "genres", default: [], null: false
    t.json "directors", default: [], null: false
    t.json "cast", default: [], null: false
    t.string "poster_path"
    t.string "backdrop_path"
    t.datetime "fetched_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["tmdb_id"], name: "index_movies_on_tmdb_id", unique: true
  end

  create_table "people", id: :uuid, force: :cascade do |t|
    t.date "birthdate"
    t.string "career_length"
    t.string "country"
    t.datetime "created_at", null: false
    t.string "ethnicity"
    t.string "eye_color"
    t.string "fake_tits"
    t.boolean "favorite", default: false, null: false
    t.string "height"
    t.string "instagram"
    t.string "kind", default: "person", null: false
    t.string "measurements"
    t.string "name"
    t.string "piercings"
    t.string "tattoos"
    t.string "twitter"
    t.datetime "updated_at", null: false
    t.string "url"
    t.string "note"
    t.index ["kind"], name: "index_people_on_kind"
    t.index ["name"], name: "index_people_on_name"
  end

  create_table "people_video_markers", id: false, force: :cascade do |t|
    t.uuid "person_id", null: false
    t.uuid "video_marker_id", null: false
    t.index ["person_id"], name: "index_people_video_markers_on_person_id"
    t.index ["video_marker_id"], name: "index_people_video_markers_on_video_marker_id"
  end

  create_table "person_aliases", id: :uuid, force: :cascade do |t|
    t.uuid "person_id", null: false
    t.string "name", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_person_aliases_on_name"
    t.index ["person_id", "name"], name: "index_person_aliases_on_person_id_and_name", unique: true
  end

  create_table "scans", id: :uuid, force: :cascade do |t|
    t.uuid "library_id", null: false
    t.string "status", default: "waiting", null: false
    t.integer "total"
    t.integer "done", default: 0, null: false
    t.string "active_job_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "seconds_left"
    t.index ["library_id"], name: "index_scans_on_library_id", unique: true
  end

  create_table "scraped_items", id: :uuid, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.date "date"
    t.string "description"
    t.integer "episode"
    t.string "gallery_filename"
    t.string "gallery_url"
    t.string "models"
    t.string "rating"
    t.uuid "studio_id", null: false
    t.string "tags"
    t.string "title"
    t.datetime "updated_at", null: false
    t.string "url"
    t.string "video_filename"
    t.string "video_url"
    t.index ["studio_id"], name: "index_scraped_items_on_studio_id"
  end

  create_table "screenshots", id: :uuid, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.float "timecode"
    t.datetime "updated_at", null: false
    t.uuid "video_id", null: false
    t.index ["video_id"], name: "index_screenshots_on_video_id"
  end

  create_table "seasons", id: :uuid, force: :cascade do |t|
    t.uuid "show_id", null: false
    t.integer "number"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.json "tmdb"
    t.index ["show_id", "number"], name: "index_seasons_on_show_id_and_number", unique: true
  end

  create_table "sessions", id: :uuid, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.string "token", null: false
    t.string "oidc_sid"
    t.datetime "expires_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["oidc_sid"], name: "index_sessions_on_oidc_sid"
    t.index ["token"], name: "index_sessions_on_token", unique: true
    t.index ["user_id"], name: "index_sessions_on_user_id"
  end

  create_table "settings", id: :uuid, force: :cascade do |t|
    t.boolean "visage_enabled", default: false, null: false
    t.string "visage_url"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "oidc_issuer"
    t.string "oidc_client_id"
    t.string "oidc_client_secret"
    t.boolean "loop_markers", default: false, null: false
    t.string "tmdb_key"
  end

  create_table "shares", id: :uuid, force: :cascade do |t|
    t.uuid "video_id", null: false
    t.string "token", null: false
    t.string "title", null: false
    t.datetime "expires_at"
    t.string "state", default: "waiting", null: false
    t.integer "play_count", default: 0, null: false
    t.datetime "last_played_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["expires_at"], name: "index_shares_on_expires_at"
    t.index ["token"], name: "index_shares_on_token", unique: true
    t.index ["video_id"], name: "index_shares_on_video_id"
  end

  create_table "show_sources", id: :uuid, force: :cascade do |t|
    t.uuid "show_id", null: false
    t.uuid "jellyfin_server_id"
    t.string "external_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["external_id"], name: "index_show_sources_on_external_id", unique: true, where: "jellyfin_server_id IS NULL"
    t.index ["jellyfin_server_id", "external_id"], name: "index_show_sources_on_jellyfin_server_id_and_external_id", unique: true
    t.index ["show_id"], name: "index_show_sources_on_show_id"
  end

  create_table "shows", id: :uuid, force: :cascade do |t|
    t.string "title", null: false
    t.string "details"
    t.date "date"
    t.integer "rating"
    t.string "tvdb_id"
    t.string "tmdb_id"
    t.string "imdb_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "former_title"
    t.string "tmdb_match"
    t.json "tmdb_guesses"
    t.json "tmdb"
    t.datetime "tmdb_looked_at"
    t.index ["imdb_id"], name: "index_shows_on_imdb_id"
    t.index ["tmdb_id"], name: "index_shows_on_tmdb_id"
    t.index ["tvdb_id"], name: "index_shows_on_tvdb_id"
  end

  create_table "strangers", id: :uuid, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
  end

  create_table "studios", id: :uuid, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name"
    t.datetime "updated_at", null: false
    t.string "url"
    t.index ["name"], name: "index_studios_on_name"
  end

  create_table "taggings", id: :uuid, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.uuid "tag_id"
    t.uuid "taggable_id"
    t.string "taggable_type"
    t.datetime "updated_at", null: false
    t.index ["tag_id"], name: "index_taggings_on_tag_id"
    t.index ["taggable_type", "taggable_id"], name: "index_taggings_on_taggable_type_and_taggable_id"
  end

  create_table "tags", id: :uuid, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name"
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_tags_on_name"
  end

  create_table "transfers", id: :uuid, force: :cascade do |t|
    t.uuid "video_id", null: false
    t.uuid "user_id"
    t.string "viewer", null: false
    t.string "client", null: false
    t.string "kind", null: false
    t.string "via", default: "file", null: false
    t.bigint "size"
    t.bigint "position"
    t.bigint "bytes_sent", default: 0, null: false
    t.float "rate"
    t.datetime "measured_at", null: false
    t.bigint "measured_bytes", default: 0, null: false
    t.string "run"
    t.datetime "active_at", null: false
    t.datetime "finished_at"
    t.datetime "cut_off_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["active_at"], name: "index_transfers_on_active_at"
    t.index ["user_id"], name: "index_transfers_on_user_id"
    t.index ["video_id"], name: "index_transfers_on_video_id"
    t.index ["viewer", "video_id"], name: "index_transfers_on_viewer_and_video_id"
  end

  create_table "users", id: :uuid, force: :cascade do |t|
    t.string "issuer"
    t.string "subject"
    t.string "name"
    t.string "email"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "username"
    t.string "password_digest"
    t.index ["issuer", "subject"], name: "index_users_on_issuer_and_subject", unique: true
    t.index ["username"], name: "index_users_on_username", unique: true
  end

  create_table "video_markers", id: :uuid, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.decimal "end_seconds"
    t.decimal "seconds", null: false
    t.string "title"
    t.datetime "updated_at", null: false
    t.uuid "video_id", null: false
    t.uuid "promoted_video_id"
    t.string "promotion"
    t.float "picture_seconds"
    t.index ["promoted_video_id"], name: "index_video_markers_on_promoted_video_id"
    t.index ["video_id"], name: "index_video_markers_on_video_id"
  end

  create_table "watches", id: :uuid, force: :cascade do |t|
    t.uuid "user_id", null: false
    t.uuid "video_id", null: false
    t.float "position", default: 0.0, null: false
    t.integer "play_count", default: 0, null: false
    t.datetime "last_watched_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.boolean "continuing", default: true, null: false
    t.index ["user_id", "last_watched_at"], name: "index_watches_on_user_id_and_last_watched_at"
    t.index ["user_id", "video_id"], name: "index_watches_on_user_id_and_video_id", unique: true
    t.index ["video_id"], name: "index_watches_on_video_id"
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "contributions", "media_items", column: "video_id"
  add_foreign_key "contributions", "people"
  add_foreign_key "devices", "users"
  add_foreign_key "face_groups", "media_items", column: "video_id"
  add_foreign_key "face_groups", "strangers"
  add_foreign_key "faces", "face_groups"
  add_foreign_key "faces", "media_items", column: "video_id"
  add_foreign_key "faces", "people"
  add_foreign_key "file_copies", "libraries"
  add_foreign_key "file_copies", "media_files", column: "source_file_id", on_delete: :nullify
  add_foreign_key "file_copies", "media_items"
  add_foreign_key "libraries", "jellyfin_servers"
  add_foreign_key "mcp_connections", "users"
  add_foreign_key "media_items", "libraries"
  add_foreign_key "media_items", "studios"
  add_foreign_key "people_video_markers", "people"
  add_foreign_key "people_video_markers", "video_markers"
  add_foreign_key "person_aliases", "people"
  add_foreign_key "scans", "libraries"
  add_foreign_key "scraped_items", "studios"
  add_foreign_key "screenshots", "media_items", column: "video_id"
  add_foreign_key "seasons", "shows"
  add_foreign_key "sessions", "users"
  add_foreign_key "shares", "media_items", column: "video_id"
  add_foreign_key "show_sources", "jellyfin_servers"
  add_foreign_key "show_sources", "shows"
  add_foreign_key "taggings", "tags"
  add_foreign_key "transfers", "media_items", column: "video_id"
  add_foreign_key "transfers", "users"
  add_foreign_key "video_markers", "media_items", column: "promoted_video_id"
  add_foreign_key "video_markers", "media_items", column: "video_id"
  add_foreign_key "watches", "media_items", column: "video_id"
  add_foreign_key "watches", "users"

  # Virtual tables defined in this database.
  # Note that virtual tables may not work with other database engines. Be careful if changing database.
  create_virtual_table "fts_media_items", "fts5", ["title", "parsed_title", "details", "path", "media_item_id UNINDEXED"]
end
