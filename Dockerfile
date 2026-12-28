FROM ruby:4.1.0-slim

# Install system dependencies
RUN apt-get update -qq \
  && apt-get install -y --no-install-recommends \
    ffmpeg \
    imagemagick \
    libvips42 \
    libgomp1 \
    curl \
    nodejs \
    build-essential \
    git \
  && rm -rf /var/lib/apt/lists/*

# Set working directory
WORKDIR /app

# Install Ruby dependencies
COPY Gemfile Gemfile.lock ./
RUN bundle install

# Fetch face model weights as a cached layer (skips on rebuilds unless the
# script changes) so a code change doesn't re-download ~190MB.
COPY bin/fetch-face-models ./bin/fetch-face-models
RUN ./bin/fetch-face-models

# Copy application code
COPY . .

# Expose Puma port
EXPOSE 3000

# Set environment variables
ENV RAILS_ENV=production
ENV RAILS_LOG_TO_STDOUT=true
ENV RAILS_SERVE_STATIC_FILES=true

# Compile assets, including the Tailwind CSS, which is not in git
RUN SECRET_KEY_BASE_DUMMY=1 bundle exec rails assets:precompile

# Start Puma
CMD ["bundle", "exec", "puma", "-C", "config/puma.rb"]
