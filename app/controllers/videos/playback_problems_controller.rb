# The player says here that a stream stopped, which the server can't see for itself.
# It's reported like any other error.
class Videos::PlaybackProblemsController < ApplicationController
  NUMBERS = %w[position buffered ready_state attempt code].freeze

  rate_limit to: 30, within: 1.minute, with: -> { head :too_many_requests }

  # POST /videos/:id/playback_problem
  def create
    video = Video.find(params[:video_id])
    problem = PlaybackProblem::KINDS[params[:kind].to_s]
    return head :unprocessable_entity unless problem

    stream = params[:stream].to_s.truncate(60)
    playback = params.permit(*NUMBERS).to_h.filter_map { |name, value|
      number = Float(value, exception: false)
      [name, number.round(1)] if number&.finite?
    }.to_h
    playback["browser"] = request.user_agent.to_s.truncate(200)

    # The message is the same each time, so that Splat puts them together
    Rails.error.report(problem.new("#{stream} #{params[:kind].to_s.humanize(capitalize: false)}"),
      handled: true, severity: :warning, context: {video_id: video.id, playback: playback})
    head :no_content
  end
end
