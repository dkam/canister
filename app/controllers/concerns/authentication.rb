# Every page and stream needs a signed-in browser. Rails' own file routes get this
# too, in config/initializers/active_storage_authentication.rb.
module Authentication
  extend ActiveSupport::Concern

  COOKIE = :canister_session

  included do
    before_action :require_authentication
  end

  class_methods do
    def allow_unauthenticated_access(**options)
      skip_before_action :require_authentication, **options
    end
  end

  private

  def signed_in?
    Current.session ||= Session.find_by_cookie(cookies.signed[COOKIE])
    Current.session.present?
  end

  def require_authentication
    return if signed_in?
    # Only pages go to the sign-in page. A script or a player would take it for
    # the answer it asked for.
    return head :unauthorized unless request.get? && request.accept.to_s.include?("text/html")

    session[:return_to] = request.fullpath
    routes = Rails.application.routes.url_helpers
    redirect_to Setup.open? ? routes.setup_path : routes.login_path
  end

  def sign_in(user, oidc_sid: nil)
    return_to = session[:return_to]
    reset_session
    Session.expired.delete_all
    Current.session = user.sessions.create!(oidc_sid: oidc_sid)
    cookies.signed[COOKIE] = {value: Current.session.token, expires: Current.session.expires_at,
                              httponly: true, same_site: :lax, secure: request.ssl?}
    redirect_to url_from(return_to) || root_path
  end

  def sign_out
    Current.session&.destroy
    Current.session = nil
    cookies.delete(COOKIE)
    reset_session
  end
end
