# Be sure to restart your server when you modify this file.

# Configure sensitive parameters which will be filtered from the log file.
# Signed bucket URLs are logged when /videos/:id/stream redirects to them.
Rails.application.config.filter_parameters += [:password, :access_token, "X-Amz-Signature", :secret, :setup_code, :logout_token, /\Acode\z/]
