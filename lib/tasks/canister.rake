namespace :canister do
  desc "Show the setup code again, while nobody has signed in"
  task setup_code: :environment do
    abort "This Canister has been claimed, so there is no setup code." unless Setup.open?

    puts Setup.banner
  end

  desc "Forget the sign-in provider and sign everyone out, then show a setup code"
  task reset_login: :environment do
    Setup.reopen!
    puts Setup.banner
  end
end
