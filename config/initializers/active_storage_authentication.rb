# Rails serves stored pictures itself, and takes uploads, without asking who's there.
Rails.application.config.to_prepare do
  ActiveStorage::BaseController.include Authentication
end
