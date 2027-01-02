# Which episode of which show a video is, for when its file's name doesn't say or is wrong
class Videos::EpisodesController < ApplicationController
  NEW = "new:"
  Choice = Struct.new(:show, :season, :number, :last_number)

  before_action :set_video

  # GET /videos/:video_id/episode
  def show
    season = @video.season
    @choice = Choice.new((season&.show || @video.likely_show)&.id, season&.number, @video.episode_number, @video.last_episode_number)
  end

  # PATCH /videos/:video_id/episode
  # show is an id, or "new:" and a title
  def update
    @choice = Choice.new(*params.values_at(:show, :season, :number, :last_number).map { |value| value.to_s.strip })
    @problem = problem
    return render :show, status: :unprocessable_entity if @problem

    numbers = [@choice.season, @choice.number, @choice.last_number].map { |number| number.presence&.to_i }
    Show.transaction do
      show = chosen_show
      @video.choose_episode(show, *numbers)
    end
    @video.look_up_show
    redirect_to (params[:from] == "unfiled") ? shows_unfiled_path : @video, status: :see_other
  end

  # DELETE /videos/:video_id/episode
  # Goes back to what the file says
  def destroy
    @video.forget_episode_choice
    redirect_to @video, status: :see_other
  end

  private

  def set_video
    @video = Video.where(made_from_marker: false).find(params[:video_id])
  end

  def problem
    numbers = [@choice.season, @choice.number, @choice.last_number].compact_blank
    if new_title ? new_title.blank? : !Show.exists?(id: @choice.show)
      "Choose a show."
    elsif !numbers.all? { |number| number.match?(/\A\d{1,4}\z/) }
      "Seasons and episodes are numbers."
    elsif @choice.last_number.present? && @choice.last_number.to_i < @choice.number.to_i
      "The last episode can’t come before the first."
    elsif @choice.last_number.present? && @choice.number.blank?
      "Say which episode is the first."
    end
  end

  def new_title = (@choice.show.delete_prefix(NEW).squish if @choice.show.start_with?(NEW))

  # "Shameless (2011)" is another show than the one from 2004
  def chosen_show
    return Show.find(@choice.show) unless new_title

    year = new_title[EpisodeName::YEAR, 1]
    title = year ? new_title.sub(EpisodeName::YEAR, "").presence : new_title
    details = title ? {title: title, date: (Date.new(year.to_i) if year&.to_i&.positive?)} : {title: new_title}
    Show.matching(**details) || Show.create!(details)
  end
end
