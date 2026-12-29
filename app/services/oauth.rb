# Lets Claude in to /mcp, following the Model Context Protocol's rules for signing in.
# Canister is both the server that is protected and the one that gives out the tokens.
# See "Claude" in CLAUDE.md.
module Oauth
  SCOPE = "canister:read"
end
