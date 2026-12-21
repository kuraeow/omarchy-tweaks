// Run with node tests/dock-pins.js after applying tweaks/dock/dock.patch to a temporary copy.
const assert = require("node:assert/strict")
const path = require("node:path")
const model = require(path.resolve(process.argv[2] || (process.env.HOME + "/.config/omarchy/plugins/kuraeow.dock"), "DockModel.js"))
const installed = new Set(["folio", "org.telegram.desktop", "app", "app.desktop"])
const read = pinned => model.pinnedIds({ pinned }, {}, id => installed.has(id))
const cli = id => model.desktopFile(id).replace(/\.desktop$/, "")

const ids = ["org.telegram.desktop", "folio", "app.desktop", "absent.desktop"]
assert.deepEqual(read(ids.map(cli)), ids)
assert.deepEqual(read(["folio.desktop", "folio", "org.telegram.desktop.desktop"]), ids.slice(0, 2).reverse())
assert.deepEqual(read(ids.slice().reverse().map(cli)), ids.slice().reverse())
assert.deepEqual(ids.filter(id => id !== cli(ids[0])), ids.slice(1))

const client = (rank, minimized = false, activated = false) => ({
  client: { lastIpcObject: { focusHistoryID: rank } },
  minimized, toplevel: { activated }
})
const recent = client(1, true)
const older = client(4)
assert.equal(model.dragTarget([]), null)
assert.equal(model.dragTarget([older, recent]), recent)
assert.equal(model.dragTarget([client(-1), recent, older]), recent)
assert.equal(model.dragTarget([recent, client(0, false, true)]), null)
assert.equal(model.dragTarget([{ toplevel: null }, older]), older)
