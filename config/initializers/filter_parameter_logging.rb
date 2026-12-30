# Be sure to restart your server when you modify this file.

# Configure sensitive parameters which will be filtered from the log file.
# Signed bucket URLs are logged when /videos/:id/stream redirects to them.
Rails.application.config.filter_parameters += [:password, :access_token, "X-Amz-Signature", :secret, :setup_code, :logout_token, /\Acode\z/, :refresh_token, :code_verifier, :tmdb_key,
  # What Jellyfin apps call their password and token
  /\Apw\z/i, /\Aapi_?key\z/i]
