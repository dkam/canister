# Shows and their episodes, without a scan
module ShowTestHelper
  def create_show(title, seasons = {1 => 3}, **attributes)
    Show.create!(title: title, **attributes).tap do |show|
      seasons.each { |number, episodes| (1..episodes).each { |episode| create_episode(show, number, episode) } }
    end
  end

  def create_episode(show, season, number, title: "#{show.title} #{season}x#{number}", path: "#{SecureRandom.hex(4)}.mkv", duration: 1000, **attributes)
    create_item(Video, path, title: title, duration: duration, episode_number: number,
      season: show.seasons.find_or_create_by!(number: season), **attributes)
  end

  def create_item(type, path, **attributes)
    type.new(path: path, **attributes).tap do |item|
      item.checksums.build(checksum_type: :opensubtitles, hash_value: SecureRandom.hex(8))
      item.save!
    end
  end
end
