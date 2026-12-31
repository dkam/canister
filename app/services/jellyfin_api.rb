# Lets apps made for Jellyfin use Canister. The routes are under /jellyfin, and are
# the ones Rivulet and Streamyfin ask for. See "Jellyfin Apps" in CLAUDE.md.
module JellyfinApi
  # Apps check these before they connect. The routes here are as they are in this
  # version of Jellyfin.
  PRODUCT = "Jellyfin Server"
  VERSION = "12.1.0"

  # The languages an app offers for sound and subtitles, by their codes. Files use the
  # last three-letter code of those that have two.
  LANGUAGES = [
    %w[ar ara Arabic], %w[bg bul Bulgarian], %w[ca cat Catalan], %w[zh zho chi Chinese], %w[hr hrv Croatian], %w[cs ces cze Czech],
    %w[da dan Danish], %w[nl nld dut Dutch], %w[en eng English], %w[et est Estonian], %w[fi fin Finnish], %w[fr fra fre French],
    %w[de deu ger German], %w[el ell gre Greek], %w[he heb Hebrew], %w[hi hin Hindi], %w[hu hun Hungarian], %w[is isl ice Icelandic],
    %w[id ind Indonesian], %w[ga gle Irish], %w[it ita Italian], %w[ja jpn Japanese], %w[ko kor Korean], %w[lv lav Latvian],
    %w[lt lit Lithuanian], %w[mi mri mao Māori], %w[ms msa may Malay], %w[no nor Norwegian], %w[fa fas per Persian], %w[pl pol Polish],
    %w[pt por Portuguese], %w[ro ron rum Romanian], %w[ru rus Russian], %w[sr srp Serbian], %w[sk slk slo Slovak], %w[sl slv Slovenian],
    %w[es spa Spanish], %w[sv swe Swedish], %w[ta tam Tamil], %w[th tha Thai], %w[tr tur Turkish], %w[uk ukr Ukrainian],
    %w[vi vie Vietnamese], %w[cy cym wel Welsh]
  ].map { |*codes, name| {name: name, codes: codes} }.freeze

  def self.language(code) = LANGUAGES.find { |language| language[:codes].include?(code) }&.fetch(:name) || code
end
