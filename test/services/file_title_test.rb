require "test_helper"

class FileTitleTest < ActiveSupport::TestCase
  {
    "2.Guns.2013.1080p.BluRay.x264.YIFY.mp4" => "2 Guns (2013)",
    "The Princess Bride 1987 1080p DSNP WEB-DL DDP5 1 H 264-BLOOM.mkv" => "The Princess Bride (1987)",
    "Aeon Flux - The Movie (2005 - 1080p BluRay).mp4" => "Aeon Flux - The Movie (2005)",
    "Westworld (1973).HD.mkv" => "Westworld (1973)",
    "Hackers [1995].avi" => "Hackers (1995)",
    "Taken.2008.1080pBrRip.x264.YIFY.mp4" => "Taken (2008)",
    "The.Accountant 2.2025.WEB-DL.1080p.mkv" => "The Accountant 2 (2025)",
    "L.A.Confidential.1997.720p.x264.AAC.mkv" => "L.A. Confidential (1997)",
    "Homicide The Movie (2000) 10bit.DVDRip.x265-budgetbits.mkv" => "Homicide The Movie (2000)",
    "Jiro Dreams of Sushi 720p.Bluray.x264.mkv" => "Jiro Dreams of Sushi",
    # The last year is the film's
    "1917.2019.1080p.BluRay.x264.mp4" => "1917 (2019)",
    "Blade.Runner.2049.2017.1080p.x264.mkv" => "Blade Runner 2049 (2017)",
    "2001.A.Space.Odyssey.1968.1080p.mkv" => "2001 A Space Odyssey (1968)",
    # Part of the name comes after the year
    "Stewart.Lee.Live.2022.Snowflake.720p.WEB-DL.X264.mp4" => "Stewart Lee Live 2022 Snowflake",
    # Which version it is
    "Total Recall (1990) RM4K (1080p BluRay x265 10bit Tigole).mkv" => "Total Recall (1990)",
    "Total.Recall.2012.EXTENDED.DC.PROPER.720p.BluRay.x264.AAC-[YTS.MX].mp4" => "Total Recall (2012) Extended Director's Cut",
    "Alien.Directors.Cut.1979.1080p.BRrip.x264.mp4" => "Alien (1979) Director's Cut",
    "Heat 1995 Directors Cut Remastered BluRay 1080p HEVC.mkv" => "Heat (1995) Director's Cut",
    "The Girl with the Dragon Tattoo (2009) Extended TV Edition Part 2 (1080p BluRay x265 r00t).mkv" => "The Girl with the Dragon Tattoo (2009) Extended TV Edition Part 2",
    "Top.Gun.Maverick.2022.IMAX.1080p.WEBRip.mkv" => "Top Gun Maverick (2022) IMAX",
    "The.Final.Cut.2004.DVDRip.mkv" => "The Final Cut (2004)",
    # Only the folder says
    "Total.Recall.2012.Directors.Cut.1080p.BluRay.x265..10bit.5,1ch(xxxpav69)/Total Recall (2012).mkv" => "Total Recall (2012) Director's Cut",
    "Top Gun - Directors Cut [1986]/Top Gun.mp4" => "Top Gun (1986) Director's Cut",
    "Ghost busters (1984)/Ghostbusters - 720p.mkv" => "Ghostbusters (1984)",
    # The folder is about something else, or another year
    "The Girl with the Dragon Tattoo (2009)/Man.Som.Hatar.Kvinnor.2009.720p.mkv" => "Man Som Hatar Kvinnor (2009)",
    "Hornets Nest [2010]/Hornets.Nest.2009.720p.mkv" => "Hornets Nest (2009)"
  }.each do |path, expected|
    test("tidies #{path}") { assert_equal expected, FileTitle.parse(path, kind: "movie") }
  end

  [
    "12 Angry Men (1957).mkv", "Three Billboards Outside Ebbing, Missouri.mp4", "Wonder Woman 1984.mkv", "A.Man.Escaped.mkv",
    "Hogfather/HogFather - Part 2.avi", "2011_David Tennant_MUCH ADO ABOUT NOTHING_Part 2.mp4", "1080p.mkv", "Films 1080p/clip.mkv",
    "Fist of Fun (1995) - DVDRip/S02E06 - 22 March 1996.mkv", "Class of 1984 (1982).mkv"
  ].each do |path|
    test("leaves #{path}") { assert_nil FileTitle.parse(path, kind: "movie") }
  end

  test "extras keep saying what they are" do
    assert_nil FileTitle.parse("Featurettes/Total Recall - The Special Effects (2012).mkv", kind: "extra")
    assert_nil FileTitle.parse("Sample/die.hard.1995.720p.x264-sample.mkv", kind: "extra")
  end

  {
    "Childish Gambino - This Is America (Official Video) [VYOjWnS4cMY].webm" => "Childish Gambino - This Is America",
    "Childish Gambino   -   This is America-276794240.mp4" => "Childish Gambino - This is America",
    "GIRLTALK - TRACKS 1-7-dgGMUhM2KdM.mp4" => "GIRLTALK - TRACKS 1-7",
    "Kylie Minogue - Dancing (Official Video) [-BDImdAfodA].webm" => "Kylie Minogue - Dancing",
    "Matt Corby - Brother (Official Audio)-gpFG7DdjTbo.webm" => "Matt Corby - Brother (Official Audio)",
    "Kylie Minogue - Slow (Live Brit Awards 2002) HD [Ysn_Lad-zsg].mp4" => "Kylie Minogue - Slow (Live Brit Awards 2002)",
    "Madonna - Hung Up (Official Video) [HD].webm" => "Madonna - Hung Up",
    "Gotye - Somebody - official music video-8UVNT4wvIGY.webm" => "Gotye - Somebody",
    "Artist - Song-Performance.mkv" => nil,
    "Bernard Fanning - Wish You Well.mp4" => nil
  }.each do |path, expected|
    test("tidies the music video #{path}") { expected ? assert_equal(expected, FileTitle.parse(path, kind: "music_video")) : assert_nil(FileTitle.parse(path, kind: "music_video")) }
  end
end
