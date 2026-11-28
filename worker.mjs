// WorkerScript side of Gazetteer.qml: owns the parsed gazetteer so the
// 183k-place index never touches the UI thread.
import * as Places from "./Places.mjs"

let ix = null

WorkerScript.onMessage = function (msg) {
  if (msg.type === "load") {
    let data
    try {
      data = JSON.parse(msg.text)
    } catch (e) {
      WorkerScript.sendMessage({ type: "error", message: "places.json: " + e })
      return
    }
    ix = Places.buildIndex(data)
    WorkerScript.sendMessage({
      type: "ready",
      countries: data.countries,
      tidToCountry: data.tidToCountry,
      idRaster: data.idRaster,
      kinds: data.kinds,
      wonders: data.wonders || [],
      count: ix.n,
    })
    return
  }
  if (!ix) return
  if (msg.type === "search") {
    WorkerScript.sendMessage({
      type: "results",
      seq: msg.seq,
      query: msg.query,
      items: Places.search(ix, msg.query, msg.limit || 9, msg.viewLon, msg.viewLat)
    })
  } else if (msg.type === "view") {
    WorkerScript.sendMessage({ type: "labels", seq: msg.seq, view: msg, items: Places.labelsForView(ix, msg) })
  } else if (msg.type === "place") {
    WorkerScript.sendMessage({ type: "place", seq: msg.seq, item: Places.placeAt(ix, msg.index) })
  } else if (msg.type === "home") {
    WorkerScript.sendMessage({ type: "home", item: Places.largestInTz(ix, msg.tz) })
  } else if (msg.type === "nearest") {
    WorkerScript.sendMessage({ type: "nearest", seq: msg.seq, item: Places.nearest(ix, msg.lon, msg.lat, msg.maxDeg, msg.kinds) })
  } else if (msg.type === "whatsHere") {
    WorkerScript.sendMessage({
      type: "whatsHere",
      seq: msg.seq,
      lon: msg.lon,
      lat: msg.lat,
      pinMode: !!msg.pinMode,
      info: Places.whatsHere(ix, msg.lon, msg.lat, msg.zoom)
    })
  }
}
