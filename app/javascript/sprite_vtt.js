/**
 * Parses a WebVTT sprite file into thumbnail descriptors.
 *
 * Each cue points at a region of a sprite sheet via `image#xywh=x,y,w,h`.
 * Image URLs are resolved relative to the VTT source.
 *
 * Returns: [{ start, end, url, x, y, w, h }]
 */
export function parseSpriteVtt(text, sourceUrl) {
  const cues = []
  const lines = text.split(/\r?\n/)
  let i = 0

  // Skip header up to the first cue timing line
  while (i < lines.length && !lines[i].includes("-->")) i++

  while (i < lines.length) {
    const match = lines[i].match(
      /(\d{2}:\d{2}:\d{2}[.,]\d{3})\s*-->\s*(\d{2}:\d{2}:\d{2}[.,]\d{3})/
    )
    if (match) {
      const start = parseTimestamp(match[1])
      const end = parseTimestamp(match[2])
      i++
      let cueText = ""
      while (i < lines.length && lines[i].trim() !== "") {
        cueText += lines[i].trim()
        i++
      }
      const region = parseRegion(cueText, sourceUrl)
      if (region) cues.push({ start, end, ...region })
    }
    i++
  }

  return cues
}

function parseTimestamp(ts) {
  const parts = ts.replace(",", ".").split(":")
  return (
    parseFloat(parts[0]) * 3600 +
    parseFloat(parts[1]) * 60 +
    parseFloat(parts[2])
  )
}

function parseRegion(text, sourceUrl) {
  const match = text.match(/^([^#]*)#xywh=(\d+),(\d+),(\d+),(\d+)$/i)
  if (!match) return null

  let url = match[1]
  if (url && !url.includes("://")) {
    const base = sourceUrl.split(/[^/]*$/)[0]
    url = base + url
  }

  return {
    url,
    x: parseInt(match[2], 10),
    y: parseInt(match[3], 10),
    w: parseInt(match[4], 10),
    h: parseInt(match[5], 10),
  }
}
