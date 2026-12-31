class JellyfinApi::UsersController < JellyfinApi::BaseController
  # GET /jellyfin/Users/Me
  def show
    render json: JellyfinApi::Presenter.user(user, settings: @device.settings)
  end

  # POST /jellyfin/Users/Configuration
  # An app's choices of languages and subtitles, which are kept for that app
  def configure
    known = JellyfinApi::Presenter::CONFIGURATION
    given = known.keys.select { |name| body.key?(name.to_s.downcase) }
    @device.update!(settings: (@device.settings || {}).merge(given.to_h { |name| [name.to_s, body[name.to_s.downcase]] }))
    head :no_content
  end

  # GET /jellyfin/Localization/Cultures
  def languages
    render json: JellyfinApi::LANGUAGES.map { |language|
      two, *three = language[:codes]
      {Name: language[:name], DisplayName: language[:name], TwoLetterISOLanguageName: two,
       ThreeLetterISOLanguageName: three.first, ThreeLetterISOLanguageNames: three}
    }
  end
end
