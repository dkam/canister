# frozen_string_literal: true

# The commit this build came from. The Dockerfile writes it to VERSION from
# --build-arg GIT_SHA. There's no such file in development, so ask git there.
#
# See config/version.rb for why this is separate from Canister::VERSION.
Rails.application.config.x.revision = begin
  version_file = Rails.root.join("VERSION")
  from_file = version_file.read.strip.presence if version_file.exist?
  from_git = `git rev-parse HEAD 2>/dev/null`.strip.presence if from_file.nil? && Rails.env.development?

  from_file || from_git || "unknown"
end

# When the image was built, which the Dockerfile writes to BUILT_AT. Nil outside one.
Rails.application.config.x.built_at = begin
  built_at_file = Rails.root.join("BUILT_AT")
  Time.iso8601(built_at_file.read.strip) if built_at_file.exist?
rescue ArgumentError
  nil
end
