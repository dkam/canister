class ExportService
  def initialize
  end

  def start
    create_folders
    @mappings = {people: [], studios: [], galleries: [], videos: [], images: []}

    export_videos
    export_images
    export_galleries
    export_people
    export_studios

    JsonUtility.save_mappings(json: @mappings)

    nil
  end

  private

  def create_folders
    FileUtils.mkdir_p(Canister::STASH_VIDEOS_DIRECTORY) unless File.directory?(Canister::STASH_VIDEOS_DIRECTORY)
    FileUtils.mkdir_p(Canister::STASH_IMAGES_DIRECTORY)
    FileUtils.mkdir_p(Canister::STASH_GALLERIES_DIRECTORY) unless File.directory?(Canister::STASH_GALLERIES_DIRECTORY)
    FileUtils.mkdir_p(Canister::STASH_PEOPLE_DIRECTORY) unless File.directory?(Canister::STASH_PEOPLE_DIRECTORY)
    FileUtils.mkdir_p(Canister::STASH_STUDIOS_DIRECTORY) unless File.directory?(Canister::STASH_STUDIOS_DIRECTORY)
  end

  def export_videos
    Video.all.each do |video|
      @mappings[:videos].push(id: video.id, path: video.path)

      json = {}
      json[:checksums] = video.checksums.map { |c| {type: c.checksum_type, value: c.hash_value} }.uniq
      json[:title] = video.title if video.title
      json[:studio] = video.studio.name if video.studio && video.studio.name
      json[:url] = video.url if video.url
      json[:date] = video.date.to_s if video.date
      json[:rating] = video.rating if video.rating
      json[:picture_seconds] = video.picture_seconds if video.picture_seconds
      json[:kind] = video.kind if video.kind_chosen?
      json[:details] = video.details if video.details
      json[:gallery_id] = video.gallery.id if video.gallery
      json[:people] = get_names(video.people) unless get_names(video.people).empty?
      # Names alone can't tell two people who share one apart
      contributions = video.contributions.map { |contribution| {person_id: contribution.person_id, kind: contribution.kind}.compact }
      json[:contributions] = contributions if contributions.any?
      json[:tags] = get_names(video.tags) unless get_names(video.tags).empty?

      if video.video_markers.count > 0
        json[:markers] = []
        video.video_markers.each { |marker|
          marker_json = {
            id: marker.id,
            title: marker.title,
            seconds: marker.seconds,
            tags: get_names(marker.tags),
            people: get_names(marker.people),
            person_ids: marker.person_ids
          }
          marker_json[:end_seconds] = marker.end_seconds if marker.end_seconds.present?
          marker_json[:picture_seconds] = marker.picture_seconds if marker.picture_seconds
          marker_json[:rating] = marker.rating if marker.rating
          json[:markers].push(marker_json)
        }
      elsif !json[:markers].nil?
        json.delete(:markers)
      end

      json[:file] = {}
      json[:file][:size] = video.size
      json[:file][:duration] = video.duration
      json[:file][:video_codec] = video.video_codec
      json[:file][:audio_codec] = video.audio_codec
      json[:file][:width] = video.width
      json[:file][:height] = video.height
      json[:file][:framerate] = video.framerate
      json[:file][:bitrate] = video.bitrate

      videoJSON_path = File.join(Canister::STASH_VIDEOS_DIRECTORY, "#{video.id}.json")

      existing_json = File.exist?(videoJSON_path) ? JSON.parse(File.read(videoJSON_path)) : nil
      next if existing_json == json.as_json

      JsonUtility.save_video(id: video.id, json: json)
    end
  end

  def export_images
    Image.includes(:checksums, :tags, :studio).find_each do |image|
      @mappings[:images].push(id: image.id, path: image.path)

      json = {
        checksums: image.checksums.map { |c| {type: c.checksum_type, value: c.hash_value} }.uniq,
        title: image.title,
        studio: image.studio&.name,
        url: image.url,
        date: image.date&.to_s,
        rating: image.rating,
        details: image.details,
        tags: get_names(image.tags).presence,
        file: {size: image.size, width: image.width, height: image.height, animated: image.animated}
      }.compact

      next if JsonUtility.image(image.id) == json.as_json

      JsonUtility.save_image(id: image.id, json: json)
    end
  end

  def export_people
    clean_people
    Person.all.each do |person|
      @mappings[:people].push(id: person.id, name: person.name)

      json = {}
      json[:name] = person.name if person.name
      json[:url] = person.url if person.url
      json[:twitter] = person.twitter if person.twitter
      json[:instagram] = person.instagram if person.instagram
      json[:birthdate] = person.birthdate if person.birthdate
      json[:ethnicity] = person.ethnicity if person.ethnicity
      json[:country] = person.country if person.country
      json[:eye_color] = person.eye_color if person.eye_color
      json[:height] = person.height if person.height
      json[:measurements] = person.measurements if person.measurements
      json[:fake_tits] = person.fake_tits if person.fake_tits
      json[:career_length] = person.career_length if person.career_length
      json[:tattoos] = person.tattoos if person.tattoos
      json[:piercings] = person.piercings if person.piercings
      json[:note] = person.note if person.note
      json[:aliases] = person.aliases.map(&:name) if person.aliases.any?
      json[:favorite] = person.favorite
      json[:kind] = person.kind if person.kind_group?
      json[:member_ids] = person.member_ids if person.members.any?
      json[:image] = Base64.encode64(person.image.download) if person.image.attached?

      next if json.empty?

      personJSON_path = File.join(Canister::STASH_PEOPLE_DIRECTORY, "#{person.id}.json")

      existing_json = File.exist?(personJSON_path) ? JSON.parse(File.read(personJSON_path)) : nil
      next if existing_json == json.as_json

      JsonUtility.save_person(id: person.id, json: json)
    end
  end

  def export_studios
    Studio.all.each do |studio|
      @mappings[:studios].push(id: studio.id, name: studio.name)

      json = {}
      json[:name] = studio.name if studio.name
      json[:url] = studio.url if studio.url
      json[:image] = Base64.encode64(studio.image.download) if studio.image.attached?

      next if json.empty?

      studioJSON_path = File.join(Canister::STASH_STUDIOS_DIRECTORY, "#{studio.id}.json")

      existing_json = File.exist?(studioJSON_path) ? JSON.parse(File.read(studioJSON_path)) : nil
      next if existing_json == json.as_json

      JsonUtility.save_studio(id: studio.id, json: json)
    end
  end

  def export_galleries
    Gallery.all.each do |gallery|
      @mappings[:galleries].push(id: gallery.id, path: gallery.path)

      json = {}
      json[:title] = gallery.title if gallery.title
      json[:people] = get_names(gallery.people) unless get_names(gallery.people).empty?
      json[:person_ids] = gallery.person_ids if gallery.person_ids.any?

      next if json.empty?

      galleryJSON_path = File.join(Canister::STASH_GALLERIES_DIRECTORY, "#{gallery.id}.json")

      existing_json = File.exist?(galleryJSON_path) ? JSON.parse(File.read(galleryJSON_path)) : nil
      next if existing_json == json.as_json

      JsonUtility.save_gallery(id: gallery.id, json: json)
    end
  end

  def get_names(objects)
    return nil unless objects

    objects.each_with_object([]) { |object, names|
      unless object.name.nil?
        names << object.name
      end
    }
  end

  def clean_people
    glob = File.join(Canister::STASH_PEOPLE_DIRECTORY, "*.json")
    Dir[glob].each do |path|
      id = File.basename(path, ".json")
      next if Person.find_by(id: id)

      Rails.logger.info("Person cleanup removing #{id}")
      File.delete(File.join(Canister::STASH_PEOPLE_DIRECTORY, "#{id}.json"))
    end
  end
end
