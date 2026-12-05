// The Displays logic, run with Node: node --test .tests/*.test.js
const test = require("node:test")
const assert = require("node:assert/strict")
const path = require("node:path")

const logic = require(path.join(__dirname, "..", "displays-logic.js"))

// Made-up monitors; real ids are the EDID's maker and product code, then its serial
const dell = { id: "DEL4321-SERIAL1", name: "DELL S2725QS", connection: "DisplayPort", active: true, main: true }
const lg = { id: "GSM5B7F-SERIAL2", name: "LG ULTRAGEAR", connection: "DisplayPort", active: true, main: false }
const benq = { id: "BNQ78E5-SERIAL3", name: "BenQ GW2780", connection: "HDMI", active: false, main: false }

const extended = { layout: "extend", monitors: [dell, lg] }
const mirrored = { layout: "clone", monitors: [dell, lg] }
const lgOnly = { layout: "single", monitors: [{ ...dell, active: false, main: false }, { ...lg, main: true }] }
const one = { layout: "single", monitors: [dell] }
// The LG and the BenQ extended, the Dell off: a layout no tile covers
const threePartial = { layout: "extend", monitors: [{ ...dell, active: false, main: false }, { ...lg, main: true },
    { ...benq, active: true }] }
const twins = { layout: "extend", monitors: [dell, { ...dell, id: "DEL4321-SERIAL9", main: false }] }

const icons = { extend: "E", clone: "C", single: "S", unknown: "U" }

test("parseState reads the helper's output and fills in what's missing", () => {
    const text = JSON.stringify({ layout: "extend", monitors: [{ id: "A-1", name: "", active: true, main: true }] })
    const parsed = logic.parseState(text)
    assert.equal(parsed.ok, true)
    assert.deepEqual(parsed.state, { layout: "extend",
        monitors: [{ id: "A-1", name: "Monitor 1", connection: "", active: true, main: true, hmonitor: 0 }] })
})

test("parseState keeps a numeric hmonitor and turns anything else into 0", () => {
    const monitor = { id: "A-1", name: "A", active: true, main: true }
    const read = hmonitor => logic.parseState(JSON.stringify({ layout: "extend", monitors: [{ ...monitor, hmonitor }] }))
        .state.monitors[0].hmonitor
    assert.equal(read(65793), 65793)
    assert.equal(read("65793"), 0)
    assert.equal(read(null), 0)
    assert.equal(read(undefined), 0)
})

test("parseState refuses output that isn't a state", () => {
    assert.equal(logic.parseState("not json").error, "The helper's output isn't JSON")
    assert.equal(logic.parseState("[]").error, "The helper's output isn't an object")
    assert.equal(logic.parseState(JSON.stringify({ error: "Windows refused clone (code 31)" })).error,
        "Windows refused clone (code 31)")
    assert.equal(logic.parseState(JSON.stringify({ layout: "sideways", monitors: [] })).error,
        "The helper's output has no layout or monitors")
    assert.equal(logic.parseState(JSON.stringify({ layout: "extend", monitors: [{ name: "X" }] })).error,
        "Monitor 1 in the helper's output has no id")
    assert.equal(logic.parseState("{}").ok, false)
})

test("errorText finds the helper's message in its error output", () => {
    assert.equal(logic.errorText('noise\n{"error":"No connected monitor has the id X"}\n', "fallback"),
        "No connected monitor has the id X")
    assert.equal(logic.errorText("Cannot validate argument on parameter 'Command'", "Exited with code 1"),
        "Exited with code 1")
    assert.equal(logic.errorText("", "Exited with code 1"), "Exited with code 1")
})

test("tiles: Extended, Mirrored, then each monitor alone", () => {
    assert.deepEqual(logic.tiles(extended), [
        { value: "extend", label: "Extended", screens: [true, true] },
        { value: "clone", label: "Mirrored", screens: [true] },
        { value: "only:DEL4321-SERIAL1", label: "DELL S2725QS only", screens: [true, false] },
        { value: "only:GSM5B7F-SERIAL2", label: "LG ULTRAGEAR only", screens: [false, true] },
    ])
    assert.equal(logic.tiles(threePartial).length, 5)
    assert.deepEqual(logic.tiles(one), [])
    assert.deepEqual(logic.tiles(null), [])
})

test("current: the tile that matches the layout in use", () => {
    assert.equal(logic.current(extended), "extend")
    assert.equal(logic.current(mirrored), "clone")
    assert.equal(logic.current(lgOnly), "only:GSM5B7F-SERIAL2")
    assert.equal(logic.current(threePartial), "")
    assert.equal(logic.current(null), "")
})

test("displayName numbers monitors that share a name", () => {
    assert.equal(logic.displayName(extended, dell), "DELL S2725QS")
    assert.equal(logic.displayName(twins, twins.monitors[1]), "DELL S2725QS (2)")
})

test("subtitle: number, connection, and main or off", () => {
    assert.equal(logic.subtitle(extended, dell), "Monitor 1 · DisplayPort · Main display")
    assert.equal(logic.subtitle(extended, lg), "Monitor 2 · DisplayPort")
    assert.equal(logic.subtitle(lgOnly, lgOnly.monitors[0]), "Monitor 1 · DisplayPort · Off")
})

test("label and layoutName put layouts in words", () => {
    assert.equal(logic.label(extended, "extend"), "Extended")
    assert.equal(logic.label(extended, "clone"), "Mirrored")
    assert.equal(logic.label(extended, "only:main"), "Main display only")
    assert.equal(logic.label(extended, "only:GSM5B7F-SERIAL2"), "LG ULTRAGEAR only")
    assert.equal(logic.label(extended, "only:GONE-1"), "A monitor that isn't connected")
    assert.equal(logic.layoutName(extended), "Extended")
    assert.equal(logic.layoutName(mirrored), "Mirrored")
    assert.equal(logic.layoutName(lgOnly), "LG ULTRAGEAR only")
    assert.equal(logic.layoutName(null), "Displays")
})

test("swapTarget: the default pair is Extended and the main display", () => {
    assert.deepEqual(logic.swapTarget(extended, undefined, undefined),
        { layout: "only:DEL4321-SERIAL1", fellBack: false })
    // With the LG alone it is the main display, so the right click goes back to Extended
    assert.deepEqual(logic.swapTarget(lgOnly, undefined, undefined), { layout: "extend", fellBack: false })
    // From any other layout, the first of the pair
    assert.deepEqual(logic.swapTarget(mirrored, undefined, undefined), { layout: "extend", fellBack: false })
})

test("swapTarget uses the saved pair, and the default when a saved monitor is gone", () => {
    assert.deepEqual(logic.swapTarget(extended, "extend", "only:GSM5B7F-SERIAL2"),
        { layout: "only:GSM5B7F-SERIAL2", fellBack: false })
    assert.deepEqual(logic.swapTarget(extended, "extend", "only:GONE-1"),
        { layout: "only:DEL4321-SERIAL1", fellBack: true })
    assert.deepEqual(logic.swapTarget(extended, "extend", "extend"), { layout: "", fellBack: false })
    assert.deepEqual(logic.swapTarget(one, undefined, undefined), { layout: "", fellBack: false })
})

test("prefsItems: two choice entries with every layout on offer", () => {
    const items = logic.prefsItems(extended)
    assert.deepEqual(items.map(item => [item.key, item.type, item.default]),
        [["swapFirst", "choice", "extend"], ["swapSecond", "choice", "only:main"]])
    assert.deepEqual(items[0].choices.map(choice => choice.value),
        ["extend", "clone", "only:main", "only:DEL4321-SERIAL1", "only:GSM5B7F-SERIAL2"])
    assert.deepEqual(items[1].choices, items[0].choices)
    assert.ok(items.every(item => typeof item.label === "string" && item.label !== ""))
})

test("customLayout: the monitors left on, never none", () => {
    assert.equal(logic.customLayout(threePartial, "DEL4321-SERIAL1", true),
        "custom:DEL4321-SERIAL1,GSM5B7F-SERIAL2,BNQ78E5-SERIAL3")
    assert.equal(logic.customLayout(threePartial, "GSM5B7F-SERIAL2", false), "custom:BNQ78E5-SERIAL3")
    assert.equal(logic.customLayout(one, "DEL4321-SERIAL1", false), "")
})

test("iconFor picks the glyph for the layout", () => {
    assert.equal(logic.iconFor(extended, icons), "E")
    assert.equal(logic.iconFor(mirrored, icons), "C")
    assert.equal(logic.iconFor(lgOnly, icons), "S")
    assert.equal(logic.iconFor({ layout: "other", monitors: [] }, icons), "U")
    assert.equal(logic.iconFor(null, icons), "U")
})

test("iconFor shows the plain icon while an error shows", () => {
    assert.equal(logic.iconFor(extended, icons, "Windows couldn't switch to Mirrored"), "U")
    assert.equal(logic.iconFor(extended, icons, ""), "E")
    assert.equal(logic.iconFor(extended, icons, undefined), "E")
})

test("tooltip names the layout and the right click", () => {
    assert.equal(logic.tooltip(extended, logic.swapTarget(extended)), "Extended. Right click: DELL S2725QS only")
    assert.equal(logic.tooltip(one, logic.swapTarget(one)), "DELL S2725QS only")
    assert.match(logic.tooltip(extended, logic.swapTarget(extended, "extend", "only:GONE-1")),
        /A monitor picked in Prefs isn't connected/)
})

test("switchError names the layout that failed", () => {
    assert.equal(logic.switchError(extended, "clone"), "Windows couldn't switch to Mirrored")
    assert.equal(logic.switchError(threePartial, "custom:BNQ78E5-SERIAL3"), "Windows couldn't turn that monitor on or off")
})
