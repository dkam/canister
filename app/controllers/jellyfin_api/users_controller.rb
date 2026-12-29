class JellyfinApi::UsersController < JellyfinApi::BaseController
  # GET /jellyfin/Users/Me
  def show
    render json: JellyfinApi::Presenter.user(user)
  end
end
