// Where a <video> element has got to in the film. The remuxed MP4 stream restarts its
// clock at zero from wherever it was asked to start, so add that back on.
export function videoTime(video) {
  const start = video.currentSrc.startsWith("http") ? new URL(video.currentSrc).searchParams.get("start") : null
  return video.currentTime + (parseFloat(start) || 0)
}
