# syntax=docker/dockerfile:1

FROM ruby:4.1.0-slim AS base

WORKDIR /app

# What the app needs while running
RUN apt-get update -qq \
  && apt-get install -y --no-install-recommends \
    curl \
    ffmpeg \
    imagemagick \
    libgomp1 \
    libvips42 \
  && rm -rf /var/lib/apt/lists/*

ENV RAILS_ENV=production \
    RAILS_LOG_TO_STDOUT=true \
    RAILS_SERVE_STATIC_FILES=true \
    BUNDLE_DEPLOYMENT=1 \
    BUNDLE_PATH=/usr/local/bundle \
    BUNDLE_WITHOUT=development:test


# Fetch face model weights in their own stage, so only a change to the script
# downloads the ~190MB again.
FROM base AS models
COPY bin/fetch-face-models ./bin/fetch-face-models
RUN ./bin/fetch-face-models


# Compilers stay in this stage and out of the final image
FROM base AS build
RUN apt-get update -qq \
  && apt-get install -y --no-install-recommends build-essential \
  && rm -rf /var/lib/apt/lists/*

COPY Gemfile Gemfile.lock ./
RUN bundle install \
  && rm -rf "$BUNDLE_PATH"/ruby/*/cache

COPY . .

# Read by config/initializers/revision.rb, so a running container knows its commit
# and when it was built
ARG GIT_SHA=unknown
RUN echo "$GIT_SHA" > VERSION && date -u +%Y-%m-%dT%H:%M:%SZ > BUILT_AT

# Compile assets, including the Tailwind CSS, which is not in git
RUN SECRET_KEY_BASE_DUMMY=1 bundle exec rails assets:precompile


FROM base
COPY --from=build /usr/local/bundle /usr/local/bundle
COPY --from=models /app/vendor/models ./vendor/models
COPY --from=build /app ./

EXPOSE 3000

ENTRYPOINT ["./bin/docker-entrypoint"]
CMD ["bundle", "exec", "puma", "-C", "config/puma.rb"]

# Last, because a new value rebuilds every layer after it
ARG VERSION=unknown
ARG GIT_SHA=unknown
LABEL org.opencontainers.image.source=https://github.com/dkam/canister \
      org.opencontainers.image.version=$VERSION \
      org.opencontainers.image.revision=$GIT_SHA
