module JsonUtility

  def self.mappings
    return nil unless File.exist? Canister::STASH_MAPPINGS_FILE
    parse Canister::STASH_MAPPINGS_FILE
  end

  def self.save_mappings(json:)
    Rails.logger.info "Saving mapping file..."
    write_json path: Canister::STASH_MAPPINGS_FILE, json: json
  end

  def self.person(id)
    path = File.join(Canister::STASH_PEOPLE_DIRECTORY, "#{id}.json")
    return nil unless File.exist? path
    parse path
  end

  def self.save_person(id:, json:)
    path = File.join(Canister::STASH_PEOPLE_DIRECTORY, "#{id}.json")
    Rails.logger.info "Saving person to #{id}.json..."
    write_json path: path, json: json
  end

  def self.video(id)
    path = File.join(Canister::STASH_VIDEOS_DIRECTORY, "#{id}.json")
    return nil unless File.exist? path
    parse path
  end

  def self.save_video(id:, json:)
    path = File.join(Canister::STASH_VIDEOS_DIRECTORY, "#{id}.json")
    Rails.logger.info "Saving video to #{id}.json..."
    write_json path: path, json: json
  end

  def self.image(id)
    path = File.join(Canister::STASH_IMAGES_DIRECTORY, "#{id}.json")
    return nil unless File.exist? path
    parse path
  end

  def self.save_image(id:, json:)
    path = File.join(Canister::STASH_IMAGES_DIRECTORY, "#{id}.json")
    Rails.logger.info "Saving image to #{id}.json..."
    write_json path: path, json: json
  end

  def self.gallery(id)
    path = File.join(Canister::STASH_GALLERIES_DIRECTORY, "#{id}.json")
    return nil unless File.exist? path
    parse path
  end

  def self.save_gallery(id:, json:)
    path = File.join(Canister::STASH_GALLERIES_DIRECTORY, "#{id}.json")
    Rails.logger.info "Saving gallery to #{id}.json..."
    write_json path: path, json: json
  end

  def self.studio(id)
    path = File.join(Canister::STASH_STUDIOS_DIRECTORY, "#{id}.json")
    return nil unless File.exist? path
    parse path
  end

  def self.save_studio(id:, json:)
    path = File.join(Canister::STASH_STUDIOS_DIRECTORY, "#{id}.json")
    Rails.logger.info "Saving studio to #{id}.json..."
    write_json path: path, json: json
  end

  private

  def self.parse(json_file)
    file = File.read json_file
    ::JSON.parse file
  rescue ::JSON::ParserError => e
    Rails.logger.warn "Failed to parse json file #{json_file}! Exception: #{e}"
  end

  def self.write_json(path:, json:)
    File.write(path, ::JSON.pretty_generate(json))
  end
end
