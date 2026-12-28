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
