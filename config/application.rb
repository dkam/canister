require_relative 'boot'

# Canister::VERSION, for initializers and anything that reports the release
require_relative 'version'

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
require "action_cable/engine"
require "action_view/railtie"
# require "sprockets/railtie"
require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Canister
  VIDEO_EXTENSIONS = %w[m4v mp4 mov wmv mkv avi flv webm].freeze
  # Formats browsers can show by themselves.
  IMAGE_CONTENT_TYPES = {
    ".jpg" => "image/jpeg",
    ".jpeg" => "image/jpeg",
    ".png" => "image/png",
    ".gif" => "image/gif",
    ".webp" => "image/webp",
    ".avif" => "image/avif"
  }.freeze
  IMAGE_EXTENSIONS = IMAGE_CONTENT_TYPES.keys.map { |ext| ext.delete_prefix(".") }.freeze
  MEDIA_EXTENSIONS = (%w[zip] + VIDEO_EXTENSIONS + IMAGE_EXTENSIONS).freeze

  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Settings in config/environments/* take precedence over those specified here.
    # Application configuration can go into files in config/initializers
    # -- all .rb files in that directory are automatically loaded after loading
    # the framework and any gems in your application.

    # Include the `lib` directory in autoload paths. Use the `ignore:` option
    # to list subdirectories that don't contain `.rb` files or that shouldn't
    # be reloaded or eager loaded.
    config.autoload_lib ignore: %w[ assets tasks rails_ext ]

    # Enable debug mode for Rails event logging so we get SQL query logs.
    # This was made necessary by the change in https://github.com/rails/rails/pull/55900
    config.after_initialize do
      Rails.event.debug_mode = true
    end

    # A video's preview picture is its first frame. By default Rails takes the next
    # keyframe or cut after that, which in a marker's clip is another moment.
    config.active_storage.video_preview_arguments = "-y -frames:v 1 -f image2"

    # Use UUID primary keys for all new tables
    config.generators do |g|
      g.orm :active_record, primary_key_type: :uuid
    end
  end
end
