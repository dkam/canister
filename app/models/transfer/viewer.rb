# Whoever a video is being sent to. The key recognises them in their next request, and the
# name is what people see.
Transfer::Viewer = Data.define(:key, :name, :user) do
  def self.browser(session, request)
    new(key: "session:#{session.id}", name: app_name(request.user_agent), user: session.user)
  end

  def self.device(device)
    new(key: "device:#{device.id}", name: device.label, user: device.user)
  end

  # Somebody with a shared link. Their address tells two of them apart, and isn't kept.
  def self.visitor(share, request)
    seen = OpenSSL::HMAC.hexdigest("SHA256", Rails.application.secret_key_base, "#{share.id} #{request.remote_ip} #{request.user_agent}")
    new(key: "share:#{seen.first(32)}", name: app_name(request.user_agent), user: nil)
  end

  # "Safari on iPhone", going by what it says about itself. An iPad says it's a Mac.
  def self.app_name(user_agent)
    agent = user_agent.to_s.scrub("")
    app = Transfer::Viewer::APPS.find { |pattern, _| agent.match?(pattern) }&.last || agent[/\A[\w .-]{1,40}(?=\/)/] || "Unknown app"
    system = Transfer::Viewer::SYSTEMS.find { |pattern, _| agent.match?(pattern) }&.last
    [app, system].compact.join(" on ")
  end
end

# Most browsers also claim to be the ones further down
Transfer::Viewer::APPS = {
  /Edg(e|A|iOS)?\// => "Edge", /OPR\// => "Opera", /Firefox\/|FxiOS\// => "Firefox",
  /Chrome\/|CriOS\// => "Chrome", /Version\/\S+.* Safari\// => "Safari"
}.freeze
Transfer::Viewer::SYSTEMS = {
  /iPhone/ => "iPhone", /iPad/ => "iPad", /Android/ => "Android", /Macintosh/ => "Mac",
  /Windows/ => "Windows", /CrOS/ => "ChromeOS", /Linux/ => "Linux"
}.freeze
