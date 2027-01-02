# Canister

A self-hosted video organizer and streaming server. Browse, tag, search, and stream your video library from any browser.

Originally forked from [StashServer](https://github.com/stashapp/StashServer) by [stashapp](https://github.com/stashapp) (since rewritten in Go as [stashapp/stash](https://github.com/stashapp/stash)). The codebase has been modernized — Rails 8, Ruby 4, Solid stack — and broadened to support all video types.

## Features

- Web UI for browsing, searching, and tagging videos (Turbo + Stimulus + Tailwind)
- Images and animated GIFs, tagged and searched like videos
- One grid for videos, GIFs and images, with tagging of several items at once
- Movies, TV and Music Videos each on their own page, across every library, with trailers and featurettes listed under their film
- TV shows with seasons, and the next episode when one ends, from Jellyfin or from file names such as `Lost/Season 1/Lost - S01E02 - Tabula Rasa.mkv`, or set by hand on a video's page
- Posters, descriptions and cast for films and TV shows, with each season's and episode's details, from [TMDB](https://www.themoviedb.org) with a free key of your own
- HLS streaming with in-browser playback
- Background processing: thumbnails, sprite sheets, preview clips, transcoding
- Multiple library backends: local filesystem, WebDAV, S3-compatible storage and other Jellyfin servers, with Plex planned
- SQLite-only — no Redis, no Postgres, no external services
- Metadata import/export (JSON)
- Watch on a phone or tablet with [Streamyfin](https://github.com/streamyfin/streamyfin), or on an Apple TV with [Rivulet](https://github.com/l984-451/Rivulet), through a Jellyfin-compatible API ([how to connect](#watching-on-a-phone-or-tv))
- Share a video, or a marked part of one, through a link that expires and needs no sign-in
- See who is watching or downloading what, on which device and how fast, under **Settings > Activity**
- Ask Claude how your libraries, scans and jobs are doing, or why a video won't play
- Single sign-on (SSO) through OpenID Connect (Clinch, Authentik, Keycloak, …), which covers Streamyfin and Rivulet too, or a username and password ([how to set it up](#signing-in))

## Requirements

| Dependency | Notes |
|---|---|
| **Ruby** | 4.1.0 |
| **ffmpeg** | Video processing, thumbnail generation, transcoding |
| **ImageMagick** | Image manipulation (sprite sheets, thumbnails) |
| **libvips** | Fast image processing (used via `ruby-vips`) |

All of these are installed automatically in the Docker image.

## Quick Start (Development)

```bash
git clone https://github.com/your-org/canister.git
cd canister
bundle install
```

Create the database and seed a default library:

```bash
bin/rails db:setup
```

This creates the SQLite databases in `storage/` and seeds a default "Local" library pointing at `/videos` (override with `VIDEO_PATH`).

Start the server:

```bash
bin/rails server
```

Open [http://localhost:3000](http://localhost:3000). Add videos to your library path, then scan:

```bash
bin/rails metadata:scan
```

## Docker

Images for `linux/amd64` and `linux/arm64` are published to `ghcr.io/dkam/canister`:

| Tag | What it is |
|---|---|
| `v1.2.3` | that release |
| `latest` | the newest release |

To use one, replace the `build:` section in the compose file with `image: ghcr.io/dkam/canister:latest`. To build your own:

```bash
docker compose up
```

The databases are created, or migrated, each time the web server starts. If you don't set `SECRET_KEY_BASE` or `RAILS_MASTER_KEY`, a key is made on the first run and kept in `storage/`.

The default `compose.yml` runs two containers from the same image, the web server and the worker that does scans, thumbnails, previews and transcodes:

```yaml
x-app: &app
  build:
    context: .
    args:
      GIT_SHA: ${GIT_SHA:-unknown}   # shown in Settings
  volumes:
    - /videos:/app/videos          # your video library (the app looks for /videos under /app)
    - /transcodes:/transcodes      # transcoded files
    - /storage:/app/storage        # SQLite databases, ActiveStorage and metadata
  environment:
    - RAILS_ENV=production
    - RAILS_LOG_TO_STDOUT=true
    - DEFAULT_LIBRARY_PATH=/videos
    - TRANSCODE_PATH=/transcodes
    - STASH_PATH=/app/storage/metadata
    - SECRET_KEY_BASE              # passed through if set in the shell or .env
    - RAILS_MASTER_KEY
    # - SENTRY_DSN=https://public_key@splat.example.com/canister   # report errors to Splat

services:
  web:
    <<: *app
    ports:
      - "5002:3000"
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:3000/up"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 30s

  jobs:
    <<: *app
    command: bin/jobs
    depends_on:
      web:
        condition: service_healthy
```

Adjust the left side of each volume mount to match your host paths. The `storage/` volume is important — it holds the SQLite databases, and the videos you make from markers (in `storage/clips`, unless you choose another library for them). Losing it means re-scanning your library.

A `.env.example` is provided as a reference for available environment variables.

## Signing In

Every page and stream needs a sign-in: single sign-on (SSO) through an OpenID Connect provider such as [Clinch](https://github.com/dkam/clinch) or a username and password. Until somebody has signed in, the web server prints a setup code in its log each time it starts:

1. Open Canister and enter the setup code. `bin/rails canister:setup_code` shows it again.
2. Register Canister with your provider, using the redirect URI on the page (`https://your-canister/auth/callback`).
3. Enter the issuer, client ID and client secret, and sign in. The first successful sign-in claims Canister and closes setup.

Without a provider, which is handy in development, skip steps 2 and 3 and choose a username and password on the same page. That makes one account. You can connect a provider to it later under Settings, and then turn the password off.

Your provider decides who gets in, and everyone it lets in can do everything. In Clinch, that's the groups allowed to use the application. A sign-in lasts 30 days. To have it end when someone signs out at the provider, also register the back-channel logout URI (`https://your-canister/oidc/logout`).

You can change the provider later under Settings. If nobody can sign in any more, or you forget the password, `bin/rails canister:reset_login` forgets the provider and opens setup again. Your library isn't touched.

Behind a reverse proxy, pass on `Host` (with its port) and `X-Forwarded-Proto`, or the redirect URI will be wrong.

## Film and TV details

Canister can look up your films and TV shows on [TMDB](https://www.themoviedb.org). Get a free key from [your TMDB account](https://www.themoviedb.org/settings/api) and add it under **Settings > General**. What you already have is matched straight away, new films as they're found, and new shows and episodes at the end of a scan.

A film is matched by itself only when its title, year and running time agree. The others wait under **Movies > Needs matching** for you to pick. A show is matched when its title fits and TMDB has the same episodes, going by the year and the episodes' titles too if the files say them. The others wait under **TV > Needs matching**. Anything you type yourself is kept, and **Wrong film?** or **Wrong show?** on its page undoes a match.

Canister sends TMDB the title and year of each film and show, and your browser loads pictures of the cast from there. Nothing is sent without a key. This product uses the TMDB API but is not endorsed or certified by TMDB.

## Watching on a Phone or TV

Canister answers apps made for Jellyfin. It has been built for two free ones: [Streamyfin](https://apps.apple.com/app/streamyfin/id6593660679) for iPhone, iPad and Android, which can download videos to watch offline, and [Rivulet](https://apps.apple.com/app/rivulet-player/id6756892857) for Apple TV:

1. In the app, add a Jellyfin server with the address shown in Canister under **Settings > Devices**, such as `https://your-canister/jellyfin`.
2. Choose Quick Connect. The app shows a code.
3. Enter the code under **Settings > Devices**.

This works with single sign-on, because you approve the app from a browser that's signed in to Canister. The app never asks for a password, and stays connected until you remove it under **Settings > Devices**.

Your place in a video is shared with the website. TV shows appear with their seasons, and the next episode to watch. Tags appear as genres, and markers as chapters. Images don't appear yet. Apps play the original files, whatever quality you choose for playing, and each one holds a web thread while it plays.

A download at the highest quality is the original file. Choose a lower one, and Canister converts the video to a smaller H.264 MP4 while the phone downloads it, wherever the video is stored. HDR becomes ordinary colours, sound becomes stereo in the language you picked, and subtitles come along unless they're pictures (PGS or VobSub). A download can't be faster than the conversion, which takes most of the processor while it runs, and 4K takes longest. The smaller copy stays in `TRANSCODE_PATH/downloads` for a week after its last download.

Each download holds a web thread until it's done. An original that's cut off carries on where it stopped. One that's still being converted starts again from the beginning, and gets what was already made at full speed. What you watch offline is saved to Canister when the app can reach it again. Videos in a Jellyfin library that doesn't allow downloads can only be streamed.

Canister isn't affiliated with Jellyfin.

## Sharing a Video

Press **Share** on a video for a link that anyone can open without signing in. It leads to a page with the video, its title and a download button, and shows nothing else of your library. A link lasts 1, 7 or 30 days, or until you remove it. Sharing a marker that has an end makes that part into a video of its own first. **Settings > Shared links** lists every link that works, with how often it has been played.

In Messages, Discord and other apps the link shows as a card with the title, a picture and a small copy of the video. Videos over two minutes show their first 30 seconds there. Apps keep the cards they've made, so a card can outlast its link, as does any copy that somebody has downloaded.

For people outside your network, Canister needs an address that can be reached from the internet, with HTTPS for Discord. If a proxy in front of Canister has its own sign-in, leave `/s/` out of it. Someone who downloads a large file holds a web thread until it's done.

## Asking Claude

Claude can connect to Canister to look at libraries, scans, jobs, who is watching or downloading what, recent errors, why a video won't play, and the people in your videos. It can't change anything.

1. In Claude, open [Settings > Connectors](https://claude.ai/customize/connectors) and add a custom connector.
2. Enter the address shown in Canister under **Settings > Devices**, such as `https://your-canister/mcp`. Choose OAuth with Claude's own published client if it asks, and leave any client ID and secret empty.
3. Press Connect, sign in to Canister if you need to, and press **Allow**.

For Claude Code, run `claude mcp add --transport http canister https://your-canister/mcp`, then `/mcp` to sign in.

Claude connects from Anthropic's servers, so Canister needs HTTPS and an address that can be reached from the internet. Claude Code connects from your own computer, so it works on a private network too. If a proxy in front of Canister has its own sign-in, leave `/mcp`, `/oauth/token` and `/.well-known/` out of it.

Claude sees titles, people's names and notes, who is watching what and on which device, file names, paths and error messages. It never gets pictures of faces, or the data they're recognised by. Passwords, keys and tokens are taken out. Remove a connection at any time under **Settings > Devices**.

To have something to show, Canister keeps the last 500 different errors in its database, on your own server.

## Configuration

### Environment Variables

| Variable | Default | Description |
|---|---|---|
| `VIDEO_PATH` | `/videos` | Default library path (used by `db:seed`) |
| `TRANSCODE_PATH` | `./transcodes` | Directory for transcoded video files |
| `CANISTER_DOWNLOADS_MAX_SIZE_GB` | `20` | How much space smaller copies for apps can take up |
| `STASH_PATH` | `./metadata` | Metadata directory (screenshots, VTT, JSON exports) |
| `RAILS_ENV` | `development` | Set to `production` for Docker/deployment |
| `RAILS_LOG_TO_STDOUT` | — | Enable for Docker (logs go to stdout instead of files) |
| `SECRET_KEY_BASE` | made on first run in Docker | Signs sessions and links |
| `RAILS_MASTER_KEY` | — | Required in production if using encrypted credentials |
| `SENTRY_DSN` | — | Where to report errors (see [Error Reporting](#error-reporting)) |
| `SENTRY_TRACES_SAMPLE_RATE` | `1` | Share of timings to send with the errors, from `0` to `1` |
| `PORT` | `3000` | Puma listen port |
| `RAILS_MAX_THREADS` | `5` | Puma threads per worker |
| `WEB_CONCURRENCY` | `2` | Puma worker processes |

### Error Reporting

Canister can report its errors to [Splat](https://github.com/dkam/splat), or to anything else that accepts Sentry's protocol. Create a project there, copy its DSN and set it as `SENTRY_DSN` for both the web server and the worker. In `compose.yml`, uncomment the line for it. Without it, nothing is sent.

Reports cover failed requests and jobs, files that a scan couldn't read, and videos that wouldn't play. They can contain file names and library addresses, but not cookies, form contents, passwords in addresses or S3 signatures.

Splat also gets timings, so you can see which pages, jobs, queries and calls to remote libraries are slow. Every page and most jobs are timed, and one in twenty of what comes in floods: pictures, clips and the jobs a scan queues for each file. Video streams and polling aren't timed. Set `SENTRY_TRACES_SAMPLE_RATE` to send a smaller share of all of that, such as `0.2`, or `0` to send only errors. Queries are sent without the values in them, so not what you searched for.

### Database

Zero-config. SQLite databases are auto-created in `storage/` on first run:

- `storage/development.sqlite3` — app data
- `storage/production.sqlite3` — app data (production)
- `storage/cache.sqlite3` — Solid Cache
- `storage/queue.sqlite3` — Solid Queue
- `storage/cable.sqlite3` — Solid Cable

No migrations to run manually — `db:setup` handles everything.

## NGINX (Optional)

NGINX as a reverse proxy enables `X-Accel-Redirect` — Rails tells NGINX which file to serve, and NGINX streams it directly from disk. This avoids tying up a Ruby process for large file transfers.

```nginx
server {
    listen 4000;

    # Proxy to Rails
    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_set_header Host $http_host;   # with the port, which sign-in needs
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        # WebSocket support (Solid Cable / Turbo Streams)
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
    }

    # X-Accel-Redirect: serve video files directly from disk
    location /videos/ {
        internal;
        alias /path/to/your/videos/;

        # Large file streaming
        sendfile on;
        tcp_nopush on;
        aio on;
        directio 512;
    }

    # X-Accel-Redirect: serve transcoded files
    location /transcodes/ {
        internal;
        alias /path/to/your/transcodes/;

        sendfile on;
        tcp_nopush on;
    }
}
```

Replace `/path/to/your/videos/` and `/path/to/your/transcodes/` with your actual paths. Without NGINX, Rails serves files directly — fine for development, but NGINX is recommended for production.

## Rake Tasks

```bash
bin/rails metadata:scan               # scan library, checksum files, generate thumbnails
bin/rails metadata:import             # drop DB and reimport from metadata JSON
bin/rails metadata:export             # export DB to metadata JSON
bin/rails metadata:generate_sprites   # seek-bar previews, for libraries that build them
bin/rails metadata:generate_previews  # MP4 preview clips
bin/rails metadata:generate_transcodes  # transcode non-HTML5 formats
bin/rails metadata:generate_all       # run all generate tasks
bin/rails metadata:cleanup            # remove generated files for deleted videos
```

## Versions and Releases

The version is `Canister::VERSION` in `config/version.rb`, and **changing it on `main` is what cuts a release**. There is no tag to push:

1. Edit `Canister::VERSION` and get it onto `main`.
2. `.github/workflows/build.yml` builds the image for both architectures and publishes `ghcr.io/dkam/canister:vX.Y.Z` and `latest`.
3. The same run creates the `vX.Y.Z` git tag and a GitHub Release.

A pre-release, such as `0.4.0-dev`, publishes its own image tag but doesn't move `latest` and gets no git tag.

The bottom of the General tab in Settings shows the version, the commit the image was built from and when it was built. `bin/build` builds an image locally with these filled in. With compose, pass the commit yourself:

```bash
GIT_SHA=$(git rev-parse HEAD) docker compose up -d --build
```

## Library Backends

| Backend | Status |
|---|---|
| Local filesystem | Working |
| WebDAV | Working |
| S3-compatible | Working |
| Jellyfin (as source) | Working |
| Plex (as source) | Planned |

See [docs/roadmap.md](docs/roadmap.md) for future plans.

## License

MIT — see [LICENSE](LICENSE).
