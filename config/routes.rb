Rails.application.routes.draw do
  # Health check endpoint
  get "up" => "rails/health#show", :as => :rails_health_check

  # Claiming a new install, and signing in with OpenID Connect or a password
  resource :setup, only: [:show, :create, :update] do
    post :account, action: :create_account
  end
  get "login", to: "sessions#new"
  post "login", to: "sessions#create"
  post "login/password", to: "password_sessions#create"
  delete "logout", to: "sessions#destroy"
  get "auth/callback", to: "sessions#callback"
  post "oidc/logout", to: "backchannel_logouts#create"

  # Claude, which signs in with OAuth and then uses /mcp
  get ".well-known/oauth-protected-resource/mcp", to: "oauth/metadata#resource", as: :oauth_protected_resource
  get ".well-known/oauth-protected-resource", to: "oauth/metadata#resource", as: nil
  get ".well-known/oauth-authorization-server", to: "oauth/metadata#server"
  get "oauth/authorize", to: "oauth/authorizations#show"
  post "oauth/authorize", to: "oauth/authorizations#create", as: nil
  post "oauth/token", to: "oauth/tokens#create"
  match "mcp", to: "mcp#handle", via: [:get, :post, :delete]

  # A shared video, for anyone who has its link
  scope "s/:token", controller: :shared_videos, format: false do
    get "/", action: :show, as: :shared_video
    get "video.mp4", action: :video, as: :shared_video_file
    get "preview.mp4", action: :preview, as: :shared_video_preview
    get "picture.jpg", action: :picture, as: :shared_video_picture
    get "download", action: :download, as: :shared_video_download
    post "play", action: :play, as: :shared_video_play
  end

  resources :jobs, only: [:index, :show, :destroy] do
    collection do
      get :status
      post :retry
      post :discard, action: :destroy
      post "tasks/:name", action: :run_task, as: :run_task
    end
    member do
      post :retry
    end
  end

  root to: "media#index"

  # What the search box in the header finds while someone types
  get "search", to: "searches#show"

  # Everything in one grid: videos, GIFs and images
  resources :media, only: :index
  resource :media_tags, path: "media/tags", only: :update

  # The Videos page with one kind of video, across every library
  get "movies", to: "videos#index", defaults: {video_kind: "movie"}
  get "movies/matching", to: "movies/matching#index", as: :movies_matching
  get "tv/matching", to: "shows/matching#index", as: :shows_matching
  get "tv/unfiled", to: "shows/unfiled#index", as: :shows_unfiled
  get "tv", to: "videos#index", defaults: {video_kind: "tv"}
  get "music-videos", to: "videos#index", defaults: {video_kind: "music_video"}, as: :music_videos
  get "clips", to: "videos#index", defaults: {video_kind: "clip"}

  resources :videos, only: [:index, :show, :update] do
    member do
      get :stream, to: "videos/direct_streams#show"
      get :stream_mp4, to: "videos/streams#stream_mp4"
      get :stream_hls, to: "videos/streams#stream_hls"
      get "stream_hls/:segment", to: "videos/streams#stream_hls_segment", as: :stream_hls_segment
      get :screenshot
      get :preview
      get :webp
      get "vtt/chapter", to: "videos#chapter_vtt", as: :chapter_vtt
      get "vtt/sprite", to: "videos#sprite_vtt", as: :sprite_vtt
      get :sprite
    end
    resource :audio_tracks, only: :show, controller: "videos/audio_tracks"
    resource :frame_faces, only: :create, controller: "videos/frame_faces"
    resource :picture, only: [:create, :destroy], controller: "videos/pictures"
    resource :kind, only: :update, controller: "videos/kinds"
    # Which show it's an episode of
    resource :episode, only: [:show, :update, :destroy], controller: "videos/episodes"
    # Which film it is, according to TMDB
    resource :movie, only: [:show, :update, :destroy], controller: "videos/movies"
    resource :watched, only: [:create, :destroy], controller: "videos/watched"
    resource :location, only: :update, controller: "videos/locations"
    resources :copies, only: [:create, :update, :destroy], controller: "videos/copies"
    resources :shares, only: [:index, :create], controller: "videos/shares"
    resource :watch, only: [:update, :destroy], controller: "videos/watches"
    resource :playback_problem, only: :create, controller: "videos/playback_problems"
    resource :seek_previews, only: :create, controller: "videos/seek_previews"
    resource :cast_check, only: :create, controller: "videos/cast_checks"
    resource :face_combination, only: :create, controller: "videos/face_combinations"
    resources :contributions, only: :update, param: :person_id, controller: "videos/contributions"
    resources :video_markers, only: [:create, :edit, :update, :destroy] do
      resource :promotion, only: [:create, :destroy], controller: "video_markers/promotions"
      resource :share, only: [:show, :create], controller: "video_markers/shares"
      resource :tags, only: :update, controller: "video_markers/tags"
    end
  end

  resources :shows, only: [:show, :update] do
    # Which show it is, according to TMDB
    resource :tmdb, only: [:show, :update, :destroy], controller: "shows/tmdb"
    # By number, or "other" for episodes that aren't in one
    resources :seasons, only: [], param: :number do
      resource :watch, only: [:create, :destroy], controller: "shows/watches"
    end
  end

  resources :markers, only: [:index, :show] do
    resource :picture, only: [:create, :destroy], controller: "markers/pictures"
  end

  resources :images, only: [:index, :show, :update] do
    member do
      get :file
      get :thumbnail
    end
  end

  # Legacy redirects
  get "/scenes", to: redirect("/videos")
  get "/scenes/:id", to: redirect("/videos/%{id}")

  resources :people, only: [:index, :show, :create, :edit, :update] do
    collection do
      get :search
    end
    resource :merge, only: :create, controller: "people/merges"
  end

  resources :faces, only: [:update, :destroy] do
    post :ask_visage, on: :member
    post :make_primary, on: :member
  end
  resources :strangers, only: [:update, :destroy] do
    post :combine, on: :collection
    post :ask_visage, on: :member
  end
  resources :face_groups, only: [:update, :destroy] do
    post :ask_visage, on: :member
  end

  resource :settings, only: [:show, :update] do
    resource :sign_in, only: [:show, :update, :destroy], module: :settings
    resource :tmdb, only: [:update, :destroy], controller: "settings/tmdb"
    resource :activity, only: :show, module: :settings
    resources :devices, only: [:index, :create, :destroy], module: :settings
    resources :mcp_connections, only: :destroy, module: :settings
    resources :shares, only: [:index, :update, :destroy], module: :settings
  end

  # For apps made for Jellyfin. The paths are Jellyfin's, capitals and all.
  scope "jellyfin", module: :jellyfin_api, as: :jellyfin, format: false do
    get "System/Info/Public", to: "system#public_info"
    get "System/Info", to: "system#info"
    match "System/Ping", to: "system#ping", via: [:get, :post]

    get "QuickConnect/Enabled", to: "sign_ins#enabled"
    post "QuickConnect/Initiate", to: "sign_ins#initiate"
    get "QuickConnect/Connect", to: "sign_ins#status"
    post "Users/AuthenticateWithQuickConnect", to: "sign_ins#with_code"
    post "Users/AuthenticateByName", to: "sign_ins#with_password"
    post "Sessions/Logout", to: "sign_ins#destroy"
    get "Users/Me", to: "users#show"
    post "Users/Configuration", to: "users#configure"
    get "Localization/Cultures", to: "users#languages"
    get "Sessions", to: "system#sessions"
    post "Sessions/Capabilities/Full", to: "system#capabilities"
    # Where Jellyfin's website asks for a code. The code comes after a #, which the
    # browser takes along.
    get "web", to: redirect("/settings/devices", status: 302)

    get "UserViews", to: "items#libraries"
    get "Items", to: "items#index"
    get "Items/Latest", to: "items#latest"
    get "Items/Filters", to: "items#filters"
    get "Items/Suggestions", to: "items#suggestions"
    get "UserItems/Resume", to: "items#resume"
    get "Shows/NextUp", to: "shows#next_up"
    get "Shows/Upcoming", to: "items#none"
    get "Shows/:id/Seasons", to: "shows#seasons"
    get "Shows/:id/Episodes", to: "shows#episodes"
    get "Genres", to: "items#genres"
    get "Persons", to: "items#people"
    get "Studios", to: "items#studios"
    get "MediaSegments/:id", to: "items#none"
    get "Items/:id/Collections", to: "items#none"
    get "Items/:id", to: "items#show"
    get "Items/:id/Similar", to: "items#similar"

    get "Items/:id/Images/:type(/:index)", to: "images#show"
    match "Items/:id/PlaybackInfo", to: "playback#info", via: [:get, :post]
    get "Items/:id/Download", to: "playback#download"
    get "Videos/:id/stream", to: "playback#stream"
    get "Videos/:id/converted.mp4", to: "playback#converted"

    post "Sessions/Playing", to: "watches#started"
    post "Sessions/Playing/Progress", to: "watches#update"
    post "Sessions/Playing/Stopped", to: "watches#update"
    post "UserPlayedItems/:id", to: "watches#finish"
    delete "UserPlayedItems/:id", to: "watches#destroy"
    post "UserItems/:id/UserData", to: "watches#user_data"
  end

  resources :studios, only: [:index, :show]

  # Before the libraries, because it's under the same address
  resources :jellyfin_servers, path: "libraries/jellyfin", only: [:new, :create, :show, :update, :destroy] do
    member do
      post :sign_in
      post :quick_connect, action: :quick_connect_step
    end
  end

  resources :libraries do
    member do
      post :scan
      delete :scan, action: :stop_scan
    end
    collection do
      post :detect_kind
    end
  end

  resources :tags, only: [:index, :create] do
    collection do
      get :search
    end
  end

  resources :galleries, only: [:show] do
    member do
      get ":index", to: "galleries#file", as: :file
    end
  end
end
