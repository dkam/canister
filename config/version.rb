# frozen_string_literal: true

# Canister's release version — SemVer, bumped by hand when something worth naming
# changes. It's the only place the version is written down.
#
#   version   which release is this? What you say out loud.
#   revision  which commit is this? Says whether what you just built is what's
#             running. See config/initializers/revision.rb.
#
# **Bumping this file on main is what cuts a release.** .github/workflows/build.yml
# builds the image for amd64 and arm64, publishes it to ghcr.io, and creates the
# matching vX.Y.Z git tag and GitHub Release. There is no separate tag to push.
#
# A pre-release (e.g. "0.4.0-dev") publishes :v0.4.0-dev, but doesn't move :latest
# and gets no git tag.
#
# Lives in config/ rather than lib/ so it can be read without booting Rails:
#   ruby -e "require './config/version'; puts Canister::VERSION"
module Canister
  VERSION = "0.3.0"

  SOURCE_URL = "https://github.com/dkam/canister"
end
