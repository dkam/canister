# Claiming a new Canister. Until somebody has signed in, the web server prints a
# setup code in its log, and /setup asks for it before it shows anything. Being
# able to read the log is what tells the owner from whoever finds the address first.
#
# The code is derived from secret_key_base, so it isn't stored anywhere and stays
# the same across restarts. Setup closes at the first successful sign-in, not when
# the OpenID Connect details are saved, so a typo in them can't lock the owner out.
class Setup
  # No 0/O/1/I, because this is read off a terminal and typed into a browser.
  # 32 divides 256 evenly, so every character is equally likely.
  ALPHABET = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ".freeze
  LENGTH = 12

  class << self
    def open? = User.none?

    def code
      Rails.application.key_generator.generate_key("canister/setup code", LENGTH)
        .each_byte.map { |byte| ALPHABET[byte % ALPHABET.size] }
        .each_slice(4).map(&:join).join("-")
    end

    # Forgiving about case, spaces and dashes
    def correct?(given)
      ActiveSupport::SecurityUtils.secure_compare(normalise(given), normalise(code))
    end

    # Claims Canister with a username and password instead of a provider
    def create_account(attributes)
      user = User.new(attributes)
      # SQLite lets one writer in at a time, so of two submits only one finds it open
      User.transaction { open? ? user.save : user.errors.add(:base, "Someone has claimed this Canister already.") }
      user
    end

    # Called when the web server has started. See config/puma.rb.
    def announce(io = $stdout)
      return unless open?

      io.puts banner
      io.flush
    end

    # Forgets the provider and everyone who has signed in, and opens setup again.
    # The way back in when the provider is gone or its details are wrong.
    def reopen!
      User.transaction do
        User.destroy_all
        Setting.current.update!(oidc_issuer: nil, oidc_client_id: nil, oidc_client_secret: nil)
      end
    end

    def banner
      rule = "─" * 56

      <<~BANNER

        #{rule}
          Nobody has claimed this Canister yet.

          Open it in a browser and enter this setup code:

              #{code}

          It is printed at each start until someone signs in.
        #{rule}

      BANNER
    end

    private

    def normalise(given) = given.to_s.upcase.gsub(/[^A-Z0-9]/, "")
  end
end
