module ApplicationCable
  class Connection < ActionCable::Connection::Base
    identified_by :current_session

    def connect
      self.current_session = Session.find_by_cookie(cookies.signed[Authentication::COOKIE]) || reject_unauthorized_connection
    end
  end
end
