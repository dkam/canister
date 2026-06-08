class RecognizeFacesJob < ApplicationJob
  queue_as :default

  def perform
    Faces::RecognizeService.call
  end
end
