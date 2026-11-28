import QtQuick
import Quickshell.Io

// Owns the place data: parses data/places.json in a WorkerScript and answers
// search / label / lookup / reverse-geocode requests asynchronously.
Item {
  id: root

  property bool ready: false
  property string error: ""
  property var countries: []
  property var tidToCountry: ({})
  property var kinds: []
  property var wonders: []
  property int count: 0
  property var raster: null
  property int rasterW: 0
  property int rasterH: 0

  property int searchSeq: 0
  property int viewSeq: 0
  property int placeSeq: 0
  property int hereSeq: 0
  property var placeCallbacks: ({})
  property var hereCallbacks: ({})

  signal results(string query, var items)
  signal labels(var view, var items)
  signal home(var item)

  function filePath(url) {
    var s = String(url)
    if (s.indexOf("file://") === 0) s = decodeURIComponent(s.slice(7))
    return s
  }
  readonly property string dataPath: filePath(Qt.resolvedUrl("data/places.json"))

  function search(query, viewLon, viewLat) {
    root.searchSeq++
    worker.sendMessage({
      type: "search",
      seq: root.searchSeq,
      query: String(query || ""),
      limit: 9,
      viewLon: viewLon,
      viewLat: viewLat
    })
  }

  function requestLabels(view) {
    root.viewSeq++
    var msg = { type: "view", seq: root.viewSeq }
    for (var k in view) msg[k] = view[k]
    worker.sendMessage(msg)
    return root.viewSeq
  }

  function place(index, callback) {
    root.placeSeq++
    var cbs = root.placeCallbacks
    cbs[root.placeSeq] = callback
    root.placeCallbacks = cbs
    worker.sendMessage({ type: "place", seq: root.placeSeq, index: index })
  }

  function whatsHere(lon, lat, zoom, pinMode, callback) {
    root.hereSeq++
    var cbs = root.hereCallbacks
    cbs[root.hereSeq] = callback
    root.hereCallbacks = cbs
    worker.sendMessage({ type: "whatsHere", seq: root.hereSeq, lon: lon, lat: lat, zoom: zoom, pinMode: !!pinMode })
  }

  function homeFor(tz) {
    worker.sendMessage({ type: "home", tz: String(tz || "") })
  }

  // Texture id of the country at a point (0 = sea or unknown).
  function tidAt(lon, lat) {
    if (!root.raster) return 0
    var x = Math.floor((lon + 180) / 360 * root.rasterW)
    x = ((x % root.rasterW) + root.rasterW) % root.rasterW
    var y = Math.max(0, Math.min(root.rasterH - 1, Math.floor((90 - lat) / 180 * root.rasterH)))
    return root.raster[y * root.rasterW + x]
  }

  function countryIndexForTid(tid) {
    if (!tid) return -1
    var ci = root.tidToCountry[String(tid)]
    return ci === undefined ? -1 : ci
  }

  function countryAt(lon, lat) {
    var ci = countryIndexForTid(tidAt(lon, lat))
    return ci >= 0 ? root.countries[ci] : null
  }

  function decodeRaster(r) {
    var w = r.w, h = r.h, rle = r.rle
    var out = new Uint8Array(w * h)
    var pos = 0
    for (var row = 0; row < h; row++) {
      var runs = rle[pos++]
      var x = row * w
      for (var j = 0; j < runs; j++) {
        var v = rle[pos++], len = rle[pos++]
        if (v) out.fill(v, x, x + len)
        x += len
      }
    }
    root.rasterW = w
    root.rasterH = h
    root.raster = out
  }

  property string pendingText: ""
  function maybeLoad() {
    if (!worker.ready || !root.pendingText) return
    worker.sendMessage({ type: "load", text: root.pendingText })
    root.pendingText = ""
  }

  FileView {
    id: file
    path: root.dataPath
    onLoaded: {
      root.pendingText = text()
      root.maybeLoad()
    }
    onLoadFailed: function(err) {
      root.error = "Could not read " + root.dataPath
      console.warn("OmaEarth:", root.error, err)
    }
  }

  WorkerScript {
    id: worker
    source: "worker.mjs"
    onReadyChanged: root.maybeLoad()
    onMessage: function(msg) {
      if (msg.type === "ready") {
        root.countries = msg.countries
        root.tidToCountry = msg.tidToCountry
        root.kinds = msg.kinds
        root.wonders = msg.wonders || []
        root.count = msg.count
        root.decodeRaster(msg.idRaster)
        root.ready = true
      } else if (msg.type === "error") {
        root.error = msg.message
        console.warn("OmaEarth:", msg.message)
      } else if (msg.type === "results") {
        if (msg.seq === root.searchSeq) root.results(msg.query, msg.items)
      } else if (msg.type === "labels") {
        root.labels(msg.view, msg.items)
      } else if (msg.type === "place") {
        var cb = root.placeCallbacks[msg.seq]
        if (cb) {
          var cbs = root.placeCallbacks
          delete cbs[msg.seq]
          root.placeCallbacks = cbs
          cb(msg.item)
        }
      } else if (msg.type === "whatsHere") {
        var hcb = root.hereCallbacks[msg.seq]
        if (hcb) {
          var hcbs = root.hereCallbacks
          delete hcbs[msg.seq]
          root.hereCallbacks = hcbs
          hcb(msg.info, msg.lon, msg.lat, msg.pinMode)
        }
      } else if (msg.type === "home") {
        root.home(msg.item)
      }
    }
  }
}
