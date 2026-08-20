.pragma library

// URL detection for the notepad (ctrl+click / `o` opens the link under the
// cursor) and the clip rows.
//
// Recognised: http(s)://…, www.…, and bare host/path forms like
// github.com/foo. A trailing ) , . ; : ! ? is left out of the link so
// "see foo.com/bar." works as prose.

var URL_RE = /((?:https?:\/\/|www\.)[^\s<>"']+|\b[a-z0-9][a-z0-9-]*(?:\.[a-z0-9-]+)+\/[^\s<>"']*)/gi
var TRAIL_RE = /[),.;:!?]+$/

function normalizeHref(url) {
  if (/^https?:\/\//i.test(url)) return url
  return "https://" + url
}

// [{ start, end, href }] for every URL in text.
function links(text) {
  var out = []
  var s = String(text || "")
  URL_RE.lastIndex = 0
  var m
  while ((m = URL_RE.exec(s)) !== null) {
    var raw = m[0]
    var trail = TRAIL_RE.exec(raw)
    if (trail) raw = raw.slice(0, raw.length - trail[0].length)
    if (!raw) continue
    out.push({ start: m.index, end: m.index + raw.length, href: normalizeHref(raw) })
    URL_RE.lastIndex = m.index + raw.length
  }
  return out
}

// The href covering character offset `pos`, or "".
function hrefAt(text, pos) {
  var all = links(text)
  for (var i = 0; i < all.length; i++) {
    if (pos >= all[i].start && pos <= all[i].end) return all[i].href
  }
  return ""
}

function firstHref(text) {
  var all = links(text)
  return all.length ? all[0].href : ""
}
