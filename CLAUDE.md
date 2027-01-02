# Canister

Rails app for the Canister media organizer. Serves an HTML frontend using Turbo/Stimulus/Tailwind.

## Stack

- **Ruby**: 4.1.0
- **Rails**: 8.1.4.1
- **Database**: SQLite3 (`db/development.sqlite3`, `db/test.sqlite3`)
- **Frontend**: Turbo, Stimulus, Tailwind CSS, Propshaft, Importmap

## Key Gems

- `solid_cache`, `solid_queue`, `solid_cable` — Solid stack (no Redis)
- `pagy` — pagination
- `scoped_search` — search
- `streamio-ffmpeg` — video processing
- `mechanize`, `selenium-webdriver` — scrapers
- `figaro` — config via `config/application.yml`

## Configuration

App settings live in `config/application.yml` (managed by Figaro, not committed):

```yaml
stash_directory: ''
stash_metadata_directory: ''
stash_cache_directory: ''
stash_downloads_directory: ''
```

## Development

```bash
bundle install
rails s           # runs on port 3000
```

Use NGINX as a reverse proxy on port 4000 (see README for config). The app uses `X-Accel-Redirect` for file streaming.

## Rake Tasks

```bash
rails metadata:scan              # scan libraries, create records, enqueue thumbnails + previews
rails metadata:import            # drop DB and import from metadata dir
rails metadata:export            # export DB to JSON in metadata dir
rails metadata:generate_previews # enqueue preview generation for all videos
rails metadata:process_videos    # enqueue transcode jobs for videos needing processing
rails metadata:cleanup           # remove orphaned generated files
```

## Releases

`Canister::VERSION` in `config/version.rb` is the only place the version lives. Changing it on `main` publishes the Docker image, git tag and GitHub Release (`.github/workflows/build.yml`), so bump it in its own commit ("Version X.Y.Z") and never push a `v*` tag by hand. Every pull request that adds a gem must keep `x86_64-linux` and `aarch64-linux` in `Gemfile.lock`.

Settings > General > About shows which build is running: `Canister::VERSION`, `Rails.application.config.x.revision` (the commit, or `"unknown"`) and `config.x.built_at` (nil outside an image). `config/initializers/revision.rb` reads the last two from files the Dockerfile writes.

## App Structure

- `app/controllers/` — controllers (HTML views + media streaming/serving)
- `app/jobs/` — background jobs (scan, import, export, generate, clean)
- `app/models/concerns/` — `Filterable`, `Pageable`, `Sortable`, `Taggable`
- `lib/` — autoloaded and eager-loaded

## Signing In

- Every controller requires a sign-in through `Authentication`. Opt out with `allow_unauthenticated_access`, and add it to `PUBLIC` in `sessions_controller_test.rb`, which checks every route.
- `Setup` is the first run: a code printed by the web server (`config/puma.rb`) unlocks `/setup`. It's open while there are no users, so the first successful sign-in closes it.
- `Oidc::Provider` talks to the provider and checks its tokens. Its details are columns on `Setting`, saved with `Setting#update_oidc`.
- A username and password can claim it instead (`Setup.create_account`, `PasswordSessionsController`), for one account without an `issuer`.
- Saving the provider under Settings goes on to sign in there, and `User#link` adds that identity to the signed-in user. Accounts are never matched by email.
- `User` is someone who has signed in, and there are no roles. A `Session` row is a signed-in browser, so deleting it signs that browser out.
- Controller tests start signed in (`test/support/sign_in_helper.rb`).

## Settings

- `Setting` is one row with a column per setting. Read it with `Setting.current`, and add a column rather than another store.
- `/settings` has a tab for each area: General, Libraries, Jobs, Activity, Sign-in, Devices and Shared links. Libraries and Jobs keep their own URLs and controllers. `settings/_tabs` lists the tabs, and each tab's page renders it.
- A library's page (`/libraries/:id`) is settings only. Its counts link to the Videos and Images pages with `library_id` set. All, Videos and Images share `shared/_filter_sidebar`.
- `Library#seek_previews` says whether scans build seek-bar previews (the sprite and its VTT), which reads the whole video. Nil goes by the kind: off for S3 and Jellyfin. `Video#seek_previews?` asks the library of the copy that would be read. "Build seek-bar previews" on a video's page (`Video#build_seek_previews`) works whatever the library says.
- `loop_markers` ("Loop markers by default") starts off.

## Jellyfin Servers

Canister can show libraries from other people's Jellyfin servers, signed in as an ordinary user. It only reads from them.

- `JellyfinServer` holds the address and the sign-in (`/libraries/jellyfin`), by password or Quick Connect. Only the token is kept, and it's nil once the server stops accepting it. Each library picked from it is a `Library` with `kind: "jellyfin"`.
- `Jellyfin::Client` is the API and `Library::JellyfinBackend` reads the files. A file is fetched by `MediaFile#external_id`. Jellyfin makes that from the file's path, so it changes when the file moves.
- Files come from `/Videos/:id/stream?static=true`, which needs no permission to download. `copyable?` says whether the account has that permission.
- These may be on a home connection. A scan takes details and pictures from the server and reads only what the hashes need. `generates_previews?` is false, so there are no hover previews, and `seek_previews` starts off.
- Ids come from someone else's server and end up in FFmpeg command lines, so check them against `Jellyfin::Client::ID`.

## Error Reporting

- `config/initializers/sentry.rb` reports errors to Splat (a Sentry clone) when `SENTRY_DSN` is set, and does nothing otherwise. Tests blank it.
- Unhandled errors in requests and jobs are reported for you. An error that's rescued and only logged isn't, so add `Rails.error.report` if somebody should look at it. Leave it out for what's expected, such as a library being offline.
- Library addresses can hold passwords and signatures. `ErrorScrubber` removes them from every report's messages, and from the queries and addresses in timings.
- `TraceSampler` decides what's timed. A new route that streams, polls or serves pictures, or a job queued once per file, needs adding to its lists, or it drowns out the rest. Jobs don't continue the trace of what queued them.
- The browser has no Sentry of its own. The player tells `Videos::PlaybackProblemsController` when a stream stalls, fails partway or gives up, and that reports a `PlaybackProblem`.
- `ErrorReport` keeps the last 500 distinct errors in the database, whether or not `SENTRY_DSN` is set. It subscribes to `Rails.error` in both the web server and the worker, so Claude can read either's errors through `/mcp`.

## People and Faces

People are named by hand; nothing creates a `Person` automatically.

- **Paused frame**: "Who's this?" on the player finds the faces in the frame on screen (`Faces::FrameScan`), and naming one saves it as a `Face` of that person and adds them to the video.
- **Who else is in this video?**: `CastCheckJob` reads up to 81 full-size frames (162 of a long video that's quick to read), groups the faces (`Faces::Grouper`) and saves each unnamed person as a `FaceGroup` to ask about, adding to the page as it goes. It can take minutes on a remote library, so it only runs when asked. `Faces::FrameSource` picks how to read them: frames far apart are the nearest earlier keyframes, and for a remote MP4 `Faces::Mp4Index` downloads the index once instead of once per frame.
- **Strangers**: a `Stranger` is someone unnamed, with a `FaceGroup` for each video they're in, and "Unnamed people" on the People page lists them all. Every group has one, and it goes with its last group. Naming a stranger names them in every video. Skip on a video's page is only for that video.
- **Combining** (`Stranger.combine`): somebody ticks the strangers who are the same person, and nothing does it automatically. `Faces::Lookalikes` only suggests. Groups from one video become one `FaceGroup`, and its `combined_from` has the ids of the ones that went, which is how a check that's running knows. No check closes a combined group or splits it again.
- **Primary face**: a person's picture is a copy of one of their faces, picked on their page (`Person#picture_from`). `Person#primary_face?` finds which by comparing checksums, since a picture can also come from an import.
- **Names**: `name` is the one they're best known by. Every other name is a `PersonAlias`, and searches look at both (`Person.matching`). `note` ("Norwegian singer") tells apart people who share a name. Use `Person#label`, which has the note, only where someone chooses between people.
- **Pickers** for people go through `people_select.js`. Adding someone there always makes a new person, even if the name is taken. `Faces::Namer.person_from` raises `Ambiguous` when it's given a name that several people have, and the form asks which.
- **Contributions**: a `Contribution` is someone's part in a video, with an optional `kind` (actor, director or musician). Someone who did two things in a video has two rows, so `Video#people` and `Person#videos` are distinct. Change kinds with `Contribution.set_kinds`. A new kind is one more line in its enum.
- **Bands and groups** are a `Person` with `kind: "group"` and `members`, set on their edit page. Changing someone into a group keeps their videos and faces, and changing back removes the members. A group's videos and its members' are separate: being in one says nothing about the other.
- **Merging** (`PersonMerger`, on a person's edit page) moves everything to the person kept, whose blank details are filled in. The other's name becomes an alias. Anything new that belongs to a `Person` needs moving there too, or it's deleted with them.
- **Suggestions** come from the faces already saved to people (`Faces::Matcher`, comparing every named face with numo).
- **Visage** (`Faces::VisageClient`) is an optional outside lookup, off by default in Settings. It sends a picture of the face, so only ever call it from a user's click.

Detection and embedding run in-process from the models in `vendor/models` (`bin/fetch-face-models`).

## Player Size

The player is as wide as the window and never taller than it, with black bars where the video's shape doesn't fit. `#video-player .video-js` in the stylesheet sizes it from `--video-shape`, which the page sets from the database and the player corrects once the video loads. Video.js's own `fluid` sizing has no limit on height, so leave it off.

## Audio Tracks

A video with several audio tracks has an audio menu in the player. `Video#tracks` is what's in the file, and `audio_choices` gives the player each audio track with streams of its own.

- Browsers can't be told which track of the original file to play, and play the first. So the direct stream is only offered for that one, and the others are converted: `?audio=` on the HLS and MP4 streams is the track's number in the file.
- The sound is in the HLS segments, so each track has its own folder and its own FFmpeg (`Hls::SegmentCache.key`).
- `Video#learn_tracks` looks at a video scanned before tracks were kept: when its page is opened if the file is local, and otherwise when the player asks (`Videos::AudioTracksController`).
- The choice is kept in the browser's `localStorage`, for the whole show or for the one video. It's found again by its name and then its language, because every episode's file is different.
- Shares and videos made from markers still take the first track.

## Narrow Windows

Pages are used on phones, so nothing may be wider than the window: a browser zooms the whole page out to fit it. Check a new page at 320 and 390 pixels wide.

- The links in the header (`#nav-links`) are a row from 80rem wide, and below that a menu, which is a popover the browser opens and closes. Both are the same elements, styled by `.nav-links`. A new link needs the row to still fit at 80rem, or a wider breakpoint.
- Safari on an iPhone zooms in on a field whose text is under 16px. The stylesheet makes `text-xs` and `text-sm` fields 16px on touchscreens. A field sized any other way needs adding there. Never turn off zooming in the viewport tag instead.
- Tables leave out columns on a phone (`max-md:hidden`) if the same details are on the page they link to.

## Light and Dark

The menu in the header (`shared/_theme_menu`, the `theme` controller) has Light, Dark and Auto, which follows the device and is the default. The choice is kept in the browser's `localStorage`.

- `dark:` goes by a `dark` class on `<html>`, not by the device. `shared/_theme_script` sets it before the page is drawn, so a new layout needs that too.
- Everything with a colour needs a `dark:` one. Shared links' public pages are always dark.

## Search Box

The box in the header (`searches/_box`, the `quick-search` controller) opens with a click, `/`, or Cmd or Ctrl and K. It finds things while someone types, and Enter without a choice goes to All with the same words.

- `QuickSearch` finds shows, videos, people, tags, studios and images, a few of each. The group with the best match goes first. Episodes of a show that matches by name are left out, as in `MediaGrid`.
- It's a `<dialog>`, so it works over the player and in any window. The header has a wide button where there's room and only the magnifier where the links are a row.
- `/search` answers with a piece of a page, for the box alone.

## Details Panel

The details on a video's page (`.video-panel` in `videos/show` and `videos/film`) sit below the player, or in a column at the left that scrolls by itself and can shrink to a strip. A film's poster and title aren't part of it, and stay above or below the player. The buttons are in `videos/_panel_buttons`.

- The place is `data-video-panel` on `<html>` (`bottom`, `left` or `hidden`), kept in the browser's `localStorage`. Only the stylesheet moves things, so the video keeps playing and page refreshes don't undo it.
- Below 64rem wide the details are always underneath. What's in the panel goes by the window's width, so use the `beside:` variant for how it should look in the narrow column.

## Loading More

The grids load their next page as you scroll (`endless_controller.js`). `shared/_load_more` is an ordinary link to that page, which the script follows and which works without it.

- Mark the element that holds the cards with `data-endless-list`, and put the controller on something around it and the link. Each card needs a link in it, because that's how one already shown is recognised.
- Turbo's copy of the page brings Back to the same place. Reloading starts again from the top.
- A script that reads the cards needs `endless:loaded` too, as `queue_controller.js` does.
- Every order must be the same from one page to the next. `Shuffling` does that for Random, with a seed in the link.

## Page Refreshes

A video's page refreshes in place (a Turbo morph) when its thumbnail or preview is made. The player keeps its own part of the page out of that (`_keepPlayer`), because Video.js has changed those elements, and `keepOnRefresh` does the same for the filmstrip, an open marker editor and the boxes that pick tags and people. Anything else a script builds on a page that refreshes needs it too.

## Picked Pictures

"Use this frame", on the player while it's paused, makes the frame on screen the picture of the video, or of the marker on a marker's page.

- `picture_seconds` on a video or marker is where that frame is, and nil means the usual picture: a frame a fifth of the way in (or the media server's picture) for a video, the start of its clip for a marker. `PictureChoosing` sets it, and saving it queues the job that takes the picture from the file.
- A video has one `Screenshot`, replaced each time. Show it with `video_still_path`, whose address changes with `picture_version`, because browsers keep pictures for a week.
- A picked frame that the file no longer has falls back to the usual one.
- A film's TMDB poster and backdrop still win. A clip made from a marker takes the marker's frame with it, and new shared links use the picked frame.

## Watch Progress

A `Watch` is one user's place in one video: `position`, `play_count` and `last_watched_at`. It belongs to the video, not to a copy of its file.

- The player saves every 10 seconds while playing, and on pause, on leaving and at the end (`Videos::WatchesController`). A `?t=` link wins over the saved place. A marker's own page and a looping marker save nothing.
- 90% through counts as finished, which adds a play and starts from the beginning next time. The first 10 seconds don't count as started (`Watch`).
- Continue watching tops the home page when nothing is filtered (`ContinueWatching`), for films of five minutes or more and episodes of any length.
- `User#link` merges the watches of the two users. Exports don't include them.

## Activity

Settings > Activity (`Settings::ActivitiesController`) and Claude's `list_activity` show who is watching or downloading what, from `Activity`.

- A `Transfer` is one viewing or download of a video by one browser, app or visitor (`Transfer::Viewer`), however many requests it takes. It's kept for a week. Streams show only while they last, and downloads stay in the list.
- Every byte of an original file goes through Rails: nothing uses `X-Accel-Redirect`. `Transfer::Meter` counts them as Puma takes them and saves every two seconds. Give `send_byte_range` a `transfer:` in any new route that sends a video. HLS segments are counted whole, and a bucket's `direct_url` can only be seen to start.
- What's counted is what was sent, not what arrived, because a proxy may store it on the way. The page says so, and that the time left is a guess.
- Each request has a `run`, and only the latest one sets `position`, `finished_at` and `cut_off_at`, because a phone can be back before its old connection is seen to be gone.
- How far someone has played comes from their `Watch`, not from the bytes. A `Watch` doesn't say which device, so it goes to the one that was sent something last.
- A failure to save a `Transfer` is reported and never stops the video.

## Jellyfin Apps

Apps made for Jellyfin can use Canister through `/jellyfin` (`JellyfinApi`). It's built for [Rivulet](https://github.com/l984-451/Rivulet) on Apple TV and [Streamyfin](https://github.com/streamyfin/streamyfin) on phones, and has the routes they ask for. Their source shows what they need, but neither licence is MIT, so read it and copy nothing.

- `JellyfinApi::BaseController` isn't an `ApplicationController`: it takes a `Device`'s token and never a browser's cookie. A new route that needs no token goes in `PUBLIC` in `sessions_controller_test.rb`.
- **Connecting**: the app shows a code (Quick Connect), and someone signed in types it under Settings > Devices. `Device` keeps only digests of its secret and token, and stays connected until it's removed. `/jellyfin/web` leads to that page, because Streamyfin opens it with the code after the `#`. The page fills the code in, which the sign-in page keeps for it (`sessionStorage`) if nobody is signed in, and somebody still has to press Connect.
- **Ids** are Canister's own in hex (`JellyfinApi::Guid`), so there's no table of them. The server's id comes from `secret_key_base`.
- **Mapping** (`JellyfinApi::Presenter`): shows, seasons and episodes are Jellyfin's Series, Season and Episode, and any other video is a Movie. A library is `movies` or `tvshows` if it holds only one of those, or mostly the one its type or name says it's for (`VideoKind.of_library`). Otherwise it has no type, and Rivulet opens it as folders. Tags are genres, markers are chapters, and ratings are out of 10. Images aren't included yet. A film matched with TMDB has its poster and backdrop.
- **Pictures** are asked for without a token, so their `tag` is signed (`JellyfinApi::Picture`).
- **Playback** is always the original file, never a transcode, whatever bitrate the app asks for. Ranges are answered in full, because many players take a short answer for the end of the file. A player that sends an `Authorization` header isn't sent to a bucket's address, which would refuse it.
- **Downloads** (`Items/:id/Download`) are the original too, always sent by Canister with an `ETag`, so that a phone can carry on after being cut off. A library that isn't `copyable?` refuses them.
- **Smaller downloads**: `PlaybackInfo` gives a `TranscodingUrl` (`Videos/:id/converted.mp4`) when an app that takes an MP4 over `http` asks for less than the file's bitrate. Players ask for `hls` and get the original. The app asks about every episode of a season first, so only fetching the address may start anything.
- `DownloadConversion` runs ffmpeg from the web server and sends the file as it grows, because a phone won't wait for a job in a queue. ffmpeg inherits a `flock` on the `.lock` file, which is how any process knows it's still running. The file gets its real name only when it's whole, and a conversion that fails has to cut the connection, or the phone keeps half a film. Each one is kept for a week, up to `CANISTER_DOWNLOADS_MAX_SIZE_GB`.
- **Tracks**: `Video#tracks` is the sound and subtitles in the file, which Streamyfin needs to offer a choice. A scan saves them, and `learn_tracks` looks when an older video is opened or, if its library is remote, played.
- `JellyfinApi::ItemQuery` answers `/Items`. It filters films, shows, seasons and episodes each in their own table, then sorts and pages them in one query.
- Resume has what's part-way through and Next Up the episode after the last finished, both from `ContinueWatching`. Versions of an episode are one item with several `MediaSources`.
- Progress goes to the same `Watch` as the website.
- Parameter names are matched in any case, and a list can be one parameter with commas or the same one repeated. `rivulet_test.rb` and `streamyfin_test.rb` make the requests that those apps make.

## Claude

Claude can ask about this Canister through `/mcp` (`McpController`, with the `mcp` gem). It only reads: how libraries, scans and jobs are doing, who is streaming and downloading, recent errors, why a video won't play, and who is in it.

- **Tools** are classes in `app/services/mcp_tools/`, listed in `McpTools.all`. Each has an `#answer` that returns a hash. They must not change anything, or return a token, key, setting or anything about a session.
- `find_people` and `person_details` say how many faces are saved. No tool may return a picture of a face or an embedding.
- `SafeText` goes over every answer: it removes the secrets Canister has stored, and whatever looks like one. A new column that holds a secret belongs in it. Titles, paths and messages come from other people, so the server's instructions tell Claude to treat them as data.
- **Signing in** is OAuth (`Oauth`, `app/controllers/oauth/`): Claude sends the browser to `/oauth/authorize`, where someone signed in presses Allow. `Oauth::Client` accepts only Claude's own published client ids, so there's no registration and Canister never fetches an address a stranger chose.
- `McpConnection` is one approval, and keeps only digests of its tokens. Access tokens last an hour. Refresh tokens work once, and using an old one again removes the connection. Settings > Devices lists and removes them.
- `/mcp` never takes a browser's cookie, and nothing else takes its token.
- `PlaybackCheck` works out why a video won't play, without reading the file. `JobQueue` has the counts that the Jobs page shows as well.

## TV Shows

An episode is a `Video` with a `season`, an `episode_number` and, for a file that holds several, a `last_episode_number`. A `Season` belongs to a `Show`. They have tables of their own rather than being `Collection`s, because an episode is in exactly one season, and that's what says which comes next.

- A scan files episodes with `EpisodeFiler`, from `Library::Backend#episode`. `JellyfinBackend` asks the server, and the others read the file's name and folders (`EpisodeName`): `S01E02`, `1x02`, `1e02` at the start, or a number first in a season's folder. Clips and music video libraries are left alone. With `Library#find_shows` off, a scan takes a library's episodes back out of their shows. Files that are already known are filed as well, without reading them. A video's main copy decides where it belongs.
- `ShowSource` is what each Jellyfin server calls a show, or what file names do if it has no server. That's how a show renamed here is still recognised. `Show.matching` joins shows from two servers by TVDB, TMDB or IMDb id, or else by name and year. A scan only fills in what's missing, so names typed here stay.
- `Video#choose_episode` is somebody's correction (`/videos/:id/episode`, linked under a video's Type). `episode_chosen` keeps scans off it, even with `find_shows` off, until "Go by the file's name again" or a type that isn't TV. Like shows, exports don't include it.
- TV that isn't in a show is `Video.unfiled`, listed at `/tv/unfiled` and linked from the TV page. Jellyfin apps find those by searching.
- `MediaGrid` is behind All and Videos: one card for each show. Shows and episodes both have tags and ratings, and an episode that matches a filter by itself is shown by itself.
- An episode's title doesn't have the show in it. Use `Video#full_title` where nothing else says which show it is.
- Different files of one episode are separate videos, and `Season#episode_versions` puts them together.
- `ContinueWatching` has one entry for each show: the episode in progress, or the first unseen one after the last that was finished. Specials (season 0) never follow an ordinary episode. Removing a show clears `continuing` on its watches.
- A season goes with its last episode, and a show with its last season. Exports don't include shows.
- `FetchShowPicturesJob` gets a show's poster and backdrop. A show without one uses a picture from its newest episode (`Show#stand_in`).

## Video Types

Every video has a `kind`, shown as its Type: `movie`, `tv`, `music_video`, `extra`, `clip` or `other`. (`media_type` is something else: it tells videos from GIFs and images.)

- `VideoKind` works it out from the path and what's known, never from the file: an episode is `tv`, then `Library#folder_kinds`, what a Jellyfin server says (`source_kind`), a folder named after a type ("MusicVideos"), and `Library#default_video_kind`, which goes by the library's name when nil. The nearest folder wins.
- `Video` sets it before saving, and changing a library's types sorts its videos at once (`Library#sort_videos`). The main copy decides.
- `Video#choose_kind` is somebody's correction. `kind_chosen` keeps scans off it, and an episode that's no longer TV leaves its show.
- `/movies`, `/tv` and `/music-videos` are the Videos page with `video_kind` set by the route, across all libraries.
- A video made from a marker is a `clip`, and so is anything given that type, such as a folder of memes. Clips have their own page (`/clips`), a tab beside Markers, and Videos leaves them out (`Video.without_clips`) even when it's filtered. All still has them.
- Trailers, samples and featurettes are extras. `FilmExtras` matches them with their film by folder, each time it's asked. A film's page lists them, and Jellyfin apps aren't shown them.

## Titles

What a card shows is `MediaItem#display_title`: `title`, which somebody typed or a media server gave, then `parsed_title`, then the file's name. Use it instead of `title` for anything people read. `DISPLAY_TITLE_SQL` is the same for sorting.

- `FileTitle` makes `parsed_title` from the path: "2.Guns.2013.1080p.x264" is "2 Guns (2013)", with the cut after it ("Director's Cut"). It cuts only at a year in brackets or a release tag, because an ugly name is better than a wrong one. The film's folder can add the year or the cut if it has the same title.
- Music videos only lose their YouTube id and "(Official Video)". An episode's is what `EpisodeName` or TMDB calls it. Clips and images have none.
- `Video` sets it before saving, whenever the path or kind changes. Code that changes those without saving calls `Video.parse_titles`. Changing `FileTitle`'s rules needs a migration that does the same for the videos already there.

## Films from TMDB

With a TMDB key in Settings, each film gets a poster, a backdrop, a description, a certificate and its cast. Nothing is sent without a key.

- A `Movie` is what TMDB says about a film, and any number of videos (cuts, copies) can be of it. A video's own `title`, `details` and `date` always win: use `Video#film_title`, `film_details` and `release_date`. `parsed_title` uses TMDB's title once there's a match, so grids and searches have it too.
- `MovieMatcher` picks a film by itself only when the title, the year and the running time agree. The rest are `unsure` or `nothing`, with its guesses saved on the video, and wait under Movies > Needs matching (`Video.needing_a_pick`). `Video#movie_match` says how it was settled: `picked` and `removed` are somebody's choice, and nothing automatic may change them.
- `MatchMovieJob` is queued when a video becomes a film, or its path or length changes. "Match films" on the Jobs page does the ones without a match.
- `Tmdb::Client` is the API. The key can be in the address, so its errors never include one. Tests use `test/support/tmdb_test_helper.rb` and never the real thing.
- TMDB's terms are said to limit keeping its details to six months. `RefreshMoviesJob` fetches them again after five, and forgets them after six if it can't. The match stays.
- The cast is a list on the `Movie` and never makes a `Person`. "In your people" goes by name. Their pictures load from TMDB in the browser.
- The notice in Settings > About is a condition of using the API.
- `/movies` is a wall of posters (`videos/posters`) once any film is matched, and before that it's the usual grid. Its filters are the sidebar's, from `shared/_filter_sections`.
- A matched film's page is `videos/film`: the poster and backdrop, with the player hidden behind them until it plays. `film_page_controller.js` keeps which one shows on `<html>`, so that a page refresh doesn't undo it. The buttons send `canister:play` to the player.
- Jellyfin apps get the posters, backdrops, descriptions and TMDB ids.

## TV Shows from TMDB

With a TMDB key, each show gets a poster, a backdrop, a description and its cast, and its seasons and episodes get their titles and descriptions.

- `Show#tmdb` is what TMDB says about the show, and `Season#tmdb` has the season's and its episodes'. Use `Show#known_details` and `known_date`, and a video's `film_details` and `release_date`, which put what somebody typed or a media server gave first.
- A show's `title` becomes TMDB's only if it came from the files. `former_title` keeps theirs, and goes back when the match does. `Show.matching` goes by `former_title`.
- An episode's title from its file is in `parsed_title`, never `title`. Once there's a match, that's TMDB's title, unless TMDB only has a number.
- `ShowMatcher` trusts an id from a folder or a media server. Otherwise the title has to be the same and TMDB has to have the same episodes, and the year and the episodes' titles settle the rest. Others wait under TV > Needs matching (`Show.needing_a_pick`). `tmdb_match` says how it was settled, as `movie_match` does for a film. "Search TMDB" takes a TMDB id, a link to the show there or an IMDb id as well as a title.
- It's one job for each show (`MatchShowJob`), queued at the end of a scan by `Show.look_up`, never for each episode. One request gets the show with up to 17 seasons.
- `RefreshShowsJob` asks again about shows with new episodes, whose details TMDB often gets late, and about any older than five months. It forgets them after six.
- `FetchShowPicturesJob` takes a media server's pictures first. TMDB's have `tmdb` in the blob's metadata, so that only those go with the match.
- `/tv` is a wall of posters (`videos/posters`) once any show is matched.

## Markers

A `VideoMarker` is a spot in a video worth jumping to, or a stretch of one if it has `end_seconds`. Only the time is required. It can have a title, tags and people, and is named after those when it has no title (`#label`).

- **B** while watching marks the moment and carries on, and offers a box for its tags over the player (`video_markers/_quick_tags`). T goes to the box, and it leaves by itself if ignored. "Add marker" pauses and opens the editor.
- Naming someone on a marker also adds them to the video.
- `video_markers/_list` carries the markers as JSON, and the `markers` controller hands it to the player, which draws dots for spots and stacked bars for stretches.
- `/markers` (`MarkersController`) is the first of two tabs, with Clips (`markers/_tabs`). It shows them all as playing clips. `GenerateMarkerClipJob` cuts a marker's clip when it's made or moved, and "Generate missing marker clips" on the Jobs page catches any without one.
- `/markers/:id` plays only that marker, in the ordinary player (`videos/_player` with a `marker`), and "View in video" opens the film there. A spot plays for ten seconds. Until it plays it shows the frame picked for it, or the first of the marker's clip (`marker_still_path`), and nothing if there's no clip yet.
- The loop button repeats a marker that has an end. The player does the looping, and seeking outside the marker ends it. With `loop_markers` on, opening a marker's page or jumping to one starts the loop.
- "Make video" promotes a marker with an end (`MarkerPromoter`): it's re-encoded into its own file and becomes an ordinary `Video` with `made_from_marker` set. The marker keeps `promoted_video`, and changing the marker doesn't change the video.
- Those files go to the film's `Library#clips_destination`: the built-in Clips library (`Library.clips`, in `storage/clips`), or a writable local library's `clips/` folder. "Move to…" on a clip's page moves one (`ClipMover`). Canister only ever moves or deletes files it made.
- `/videos/:id?t=12.5` opens a video at that time.

## Shared Links

A `Share` is a link to one video (`/s/:token`) for people who can't sign in. Only videos are shared: sharing a marker promotes it first (`VideoMarkers::SharesController`) and then leads to sharing that video.

- `SharedVideosController` is all that the public can reach. Every action looks the share up with `Share.find_by_link`, so expiry and removal stop the page, video, download, picture and preview together. The page must show nothing else about the video or the library, load nothing from elsewhere and set no cookie. Never redirect to a bucket's address, which outlives the link.
- `PrepareShareJob` runs before the link is shown, because messaging apps fetch their card once. `SharePreparer` makes the card's picture and a small MP4 (Messages allows 10 MB in all), and a full MP4 (`converted`) if the file isn't local H.264 in an MP4 that plays everywhere.
- Plays are counted by the page's script, which preview fetchers don't run. Signed-in browsers aren't counted.
- The worker doesn't know Canister's address, so never render a link in a broadcast from a job. Refresh the page instead.
- A library that isn't `copyable?` can't have its videos shared. Expired shares are deleted every hour with their files (`config/recurring.yml`).

## Scans

A `Scan` is a library's latest scan: how far it has got, and how it ended. `Library#scan` makes the row and queues its `ScanJob`. The library's page, the Libraries list and the Jobs page show "28 of 412" and a Stop button.

- `Scan#continue?` is asked before each file, so Stop takes effect once the current file is done. A stopped scan's row is what keeps it stopped when its job runs again after a restart. An interrupted one starts again from the top, skipping what it has.
- "About 20 min left" is `Scan::Pace`'s guess, from how long recent files took. It counts only the files that weren't known when the scan began, because the others take no time. It's hidden until a minute has been measured, and when a file has taken over a minute.
- A local library's path is inside the app's folder: `/videos` and `/app/videos` are the same place in Docker. `LocalBackend#folder_problem` says why a folder can't be read, and `nothing_found_reason` why a scan of it found nothing.
- A scan only adds. One can end early, so nothing may treat the files it didn't reach as missing. `CleanService` asks the storage about each file instead.
- Stopping leaves the picture jobs of the videos already found in the queue.
- `rails metadata:scan` runs without a `Scan`, so it shows no progress. Ctrl-C stops it.

## Job Order

`config/queue.yml` gives work on media files three threads. Two take `media` (quick jobs) and then `long`, and one takes only `media`, so a picture never waits for a whole film to be read. Don't add threads: the files can be on a friend's home connection.

- A new job on media files goes in `long` if it can take more than a few seconds. Priorities in there are 0 for what somebody asked for, 10 for hover previews, 20 for transcodes and 30 for seek-bar previews.
- Jobs keep the queue and priority they were added with, so changing a class's needs a migration for those that are waiting (`PutLongJobsLast`).
- Opening a video's page moves its waiting jobs to the front (`JobQueue.hurry`), and adds none.
- A restart puts running jobs back in the queue, and they start again. Seek-bar previews of anything over 20 minutes use keyframes, and for a file on a disk or a network share they go straight to each one instead of reading the film (`GenerateSpriteService#tile_seeks`), so that costs little.
- Run ffmpeg through `FfmpegCommand` or `VideoCutter`, whose errors include what it said. Give it a `timeout` where it seeks: in a damaged film, or one with no index, finding a moment can mean reading all of it.

## Paused Jobs

When a library can't be reached, the jobs that read its files wait, and other libraries' jobs carry on. The Jobs page, the library's page and the Libraries list say so.

- A job that reads a media file includes `WaitsForLibrary`. It asks `Library::Backend#outage` before the job starts and again if it fails: an answer pauses the library (`jobs_paused_at`), and nil means the job's own file is at fault, so it fails as usual. For a local library, an empty folder counts as an outage, because that's how an unmounted disk looks.
- Waiting jobs are in a queue named after the library (`long.paused.<id>`), which no worker takes from, so a worker's queues must never be `*`. Counts of pending jobs leave them out.
- `ResumePausedJobsJob` looks every minute, and puts them back where they were. A server that doesn't answer is asked at most every five minutes.
- An error that only storage gives (`ESTALE`), or a file that can't be checked, is tried again a few times even if the library seems fine, because a network share can seem fine for a while after it's gone.
- Code that takes a failed read for an answer, such as "no duration", must call `MediaItem#check_library_reachable` first.
- Scans and copies between libraries don't use this. A copy has its own retries (`FileCopy`).

## Copying Between Libraries

"Copy to…" on a video's page copies its file to a writable local library, where it becomes another `MediaFile` of the same video. A `FileCopy` is a copy that isn't finished: `CopyFileJob` runs `FileCopier`, and the row goes once the file is recorded. The Jobs page lists them all.

- The bytes go to a hidden `.canister-<id>.part` beside the final file, which gets its real name only after `FileSampler` has compared it with the source. An existing file is never replaced.
- `bytes_copied` is saved after each flush to the disk, so a copy resumes from the lower of it and the partial file's size. A source with a new size or `Library::Backend#file_version` starts again.
- After a failure it tries again by itself (`FileCopy::RETRY_DELAYS`), then pauses until someone resumes it. Whichever job claimed the copy last is the one working on it, so starting another is harmless.
- `Library::Backend#copyable?` says whether a library's files may be copied. Pages ask while rendering, so it mustn't make a request.
- Copies have their own queue in `config/queue.yml`, so they never hold up thumbnails.

## Related Projects (in `tmp/`)

- `tmp/StashFrontend` — the original React frontend (being replaced)
- `tmp/stash` — the Go rewrite of the original Stash app (reference/upstream)

## Media Model

Videos and images share the `media_items` table through single-table inheritance: `Video < MediaItem` and `Image < MediaItem`. Use `MediaItem` for anything that spans both, such as mixed grids, search and cleanup, and the subclass otherwise.

- Shared fields and behaviour (title, rating, tags, checksums, library, search) belong in `MediaItem`. Playback, people, markers and faces are in `Video`.
- Polymorphic columns store `"MediaItem"`, not the subclass. In raw SQL the table is `media_items`, but foreign keys to a video are still named `video_id`.
- Polymorphic id columns must be `:uuid`. Ids stored as strings never match in a SQL join. `active_storage_attachments.record_id` is still a string, so look those ids up in Ruby.
- Identical files are one item. `MediaFile` is a copy of an item's file: a library and a path. The item's own `library_id` and `path` are its main copy, and changing them updates that copy's record. `MediaItem.library_id(id)` finds everything with a copy in a library.
- Read or play a file through `source`, which picks a copy that can be reached, local first. Anything that moves or deletes a file uses the item's own `library` and `path`.
- When a copy is gone, call `item.remove_file(file)`, not `destroy`. The item only goes with its last copy.
- A copy can have any number of `Checksum`s, one per type, or none. A scan looks for the OpenSubtitles hash, then compares samples from the whole file (`FileSampler`) before it calls two files the same. If neither says, it leaves the file for a later scan.
- GIFs and animated WebPs are images with `animated: true`. Browsers show the original file, and only a WebP thumbnail is generated.
- `/media` (`MediaController`, also the home page) is the mixed grid. A new media type needs an entry in `MediaItem::MEDIA_TYPES`, a radio button in the filter sidebar and a `shared/_<type>_card` partial.
- Tag several items with `MediaItem.where(...).tag_all(tag)` and `untag_all`, not a loop: they skip per-record callbacks and broadcasts.
- `Library#scan_images` turns image scanning off for one library.

## Upgrade Status

Rails upgrade **complete** — now on Rails 8.1.4.1.
Solid stack **complete** — Solid Cache, Solid Queue, Solid Cable in use (no Redis).
UUIDv7 **complete** — all primary key `id` columns use UUIDv7. Stored as 16-byte binary (`blob(16)` in SQLite), exposed as 25-char base36 strings (e.g. `"01jcqzx8h0000000000000000"`). Custom type registered in `lib/rails_ext/active_record_uuid_type.rb`; generation via `SecureRandom.uuid_v7`. No `primary_key` declarations needed in models.
HLS streaming **basic working** — HLS playback is functional.

## Roadmap

### Library Sources

`Library` model exists with `name`, `path`, `kind`, `read_only`, `default_video_kind`, `scan_images`. `MediaItem` has `belongs_to :library`. No controller/UI or seed logic yet.

A default local library should be created at first run pointing to `/videos/`. In Docker, additional libraries are mounted as volumes under `/videos/` (e.g. `/videos/movies`, `/videos/tv`). The app only ever sees container-side paths.

Supported sources (read-only or read-write):

- **Local disk** — current implementation, single hardcoded path
- **HTTP directory** — static file server / Apache/Nginx directory listings
- **WebDAV** — read-write capable
- **S3** — object storage
- **Jellyfin** — media server integration (planned)
- **Plex** — media server integration (planned)
- **DLNA** — future/maybe

### Collections (Organisational Structure)

Videos can belong to one or more `Collection` nodes at any level of the hierarchy.

```
Collection (self-referential)
  - name
  - description
  - kind: franchise, series, season, playlist, channel, album, ...
  - parent_id (optional)

VideoCollection (join table)
  - video_id
  - collection_id
  - position (ordering within the collection)
```

- A video can belong to multiple collections (e.g., a season AND the series, or two different playlists)
- Position is scoped per collection, enabling separate release order vs. watch order via different collection memberships
- Collections are hierarchical but videos can attach at any level, not just leaves

### Domain Model Renames

- `Performer` → `Person` (model), `people` (table) — routes/controller already updated
- `Scene` → `Video` (model, now in the `media_items` table)
- `Studio` → `Creator` (tbd) — covers studios, YouTube channels, bands

### Video `kind` enum

Done, with more values than first planned: see "Video Types" above.

No STI for `kind` — subclassing is overkill for a single enum field. (Videos and images do use STI, because they behave differently. Audio files would be a third subclass.) No separate `Song` or `Album` models for now — music videos get optional `song_title` on the Video model; artist is covered by the existing `Person` association. Album-as-Collection breaks down because Collection groups Videos, not Songs. Defer if a real use case emerges.

### Jellyfin API Compatibility

Implement enough of the Jellyfin REST API that existing Jellyfin clients (Infuse, mobile apps, Android TV, Roku) can connect to Canister as if it were a Jellyfin server. Core endpoints: auth, library browsing, item details, images, playback info, search, watch status. This is the primary strategy for device support — replaces DLNA. Started, for Rivulet: see "Jellyfin Apps" above.

### MCP Endpoint

Expose an MCP endpoint (`/mcp`) using Streamable HTTP transport so LLMs (Claude Code, Claude Desktop, etc.) can manage the library — renaming, tagging, categorising media. Bearer token auth, JSON-RPC protocol. Started, for reading only: see "Claude" above.

### Bonjour / mDNS Discovery

Zero-config discovery of the Canister server on the local network using `dnssd` gem and Avahi in Docker. Enables automatic server discovery by tvOS app and other clients.

### tvOS App

Native Apple TV app using TVML/TVMLKit — lightweight Swift shell with server-hosted JS/TVML templates. Paid app to support the open source project.

### Not Adding

- **yt-dlp** — media download functionality
- **Bittorrent** — torrent download functionality

### Detailed Notes

See `docs/goals.md` for detailed architecture notes and implementation plans (private, not committed).
