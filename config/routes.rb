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

  # Everything in one grid: videos, GIFs and images
  resources :media, only: :index
  resource :media_tags, path: "media/tags", only: :update

  resources :videos, only: [:index, :show, :update] do
    member do
      get :stream, to: "videos/direct_streams#show"
      get :stream_mp4, to: "videos/streams#stream_mp4"
      get :stream_hls, to: "videos/streams#stream_hls"
      get "stream_hls/:segment", to: "videos/streams#stream_hls_segment", as: :stream_hls_segment
      get :screenshot
      get "screenshot/:seconds", to: "videos#screenshot", as: :screenshot_at
      get :preview
      get :webp
      get "vtt/chapter", to: "videos#chapter_vtt", as: :chapter_vtt
      get "vtt/sprite", to: "videos#sprite_vtt", as: :sprite_vtt
      get :sprite
    end
    resource :frame_faces, only: :create, controller: "videos/frame_faces"
    resource :location, only: :update, controller: "videos/locations"
    resource :watch, only: [:update, :destroy], controller: "videos/watches"
    resource :seek_previews, only: :create, controller: "videos/seek_previews"
    resource :cast_check, only: :create, controller: "videos/cast_checks"
    resources :video_markers, only: [:create, :edit, :update, :destroy] do
      resource :promotion, only: [:create, :destroy], controller: "video_markers/promotions"
    end
  end

  resources :markers, only: [:index, :show]

  resources :images, only: [:index, :show, :update] do
    member do
      get :file
      get :thumbnail
    end
  end

  # Legacy redirects
  get "/scenes", to: redirect("/videos")
  get "/scenes/:id", to: redirect("/videos/%{id}")

  resources :people, only: [:index, :show, :create] do
    collection do
      get :search
    end
  end

  resources :faces, only: [:update, :destroy] do
    post :ask_visage, on: :member
    post :make_primary, on: :member
  end
  resources :face_groups, only: [:update, :destroy] do
    post :ask_visage, on: :member
  end

  resource :settings, only: [:show, :update] do
    resource :sign_in, only: [:show, :update, :destroy], module: :settings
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
