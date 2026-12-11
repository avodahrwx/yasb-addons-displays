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
        monitors: [{ id: "A-1", name: "Monitor 1", connection: "", active: true, main: true, hmonitor: 0, position: null,
            alias: "", display: null }], pending: null })
})

test("parseState reads the pending change", () => {
    const base = { layout: "extend", monitors: [{ ...dell, hmonitor: 1 }] }
    const read = pending => logic.parseState(JSON.stringify({ ...base, pending })).state.pending
    assert.deepEqual(read({ id: dell.id, label: "3840 × 2160 at 120 Hz", deadline: 1000 }),
        { id: dell.id, label: "3840 × 2160 at 120 Hz", deadline: 1000 })
    assert.equal(read(null), null)
    assert.equal(read(undefined), null)
    assert.equal(read({ id: "", label: "x", deadline: 1 }), null)
    assert.equal(read({ id: dell.id, label: "x", deadline: "soon" }), null)
    assert.deepEqual(read({ id: dell.id, deadline: 5 }), { id: dell.id, label: "", deadline: 5 })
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
        { value: "extend", label: "Extended", title: "Extended", screens: [true, true] },
        { value: "clone", label: "Mirrored", title: "Mirrored", screens: [true] },
        { value: "only:DEL4321-SERIAL1", label: "1 only", title: "DELL S2725QS only", monitor: "DEL4321-SERIAL1", screens: [true, false] },
        { value: "only:GSM5B7F-SERIAL2", label: "2 only", title: "LG ULTRAGEAR only", monitor: "GSM5B7F-SERIAL2", screens: [false, true] },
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

// An active monitor's display settings as the helper reports them, with made-up values
const dellSettings = {
    mode: { width: 3840, height: 2160, hz: 59.94, rate: 59 },
    rotation: 0,
    hdr: { supported: true, on: false },
    modes: [
        { width: 1920, height: 1080, rates: [60, 120, 59] },
        { width: 3840, height: 2160, rates: [120, 60, 59, 23, 24] },
        { width: 2560, height: 1440, rates: [100, 120] },
    ],
    native: { width: 3840, height: 2160 },
}

function parsedDell(extra) {
    const text = JSON.stringify({ layout: "extend", monitors: [{ ...dell, hmonitor: 1, ...dellSettings, ...extra }] })
    return logic.parseState(text).state.monitors[0]
}

test("parseState reads an active monitor's display settings", () => {
    const display = parsedDell({}).display
    assert.deepEqual(display, {
        width: 3840, height: 2160, rate: 59, hz: 59.94, rotation: 0, hdrSupported: true, hdrOn: false,
        modes: [
            { width: 1920, height: 1080, rates: [120, 60, 59] },
            { width: 3840, height: 2160, rates: [120, 60, 59, 24, 23] },
            { width: 2560, height: 1440, rates: [120, 100] },
        ],
        native: { width: 3840, height: 2160 },
    })
})

test("parseState gives no display settings to a monitor that's off or has none", () => {
    assert.equal(parsedDell({ active: false }).display, null)
    assert.equal(parsedDell({ mode: undefined }).display, null)
    assert.equal(parsedDell({ mode: { width: 0, height: 2160, rate: 59 } }).display, null)
})

test("parseState drops broken modes and fills in the rest", () => {
    const display = parsedDell({
        modes: [{ width: 1920, height: 1080, rates: [60, "x", -1, 59.5] }, { width: "1", height: 2, rates: [60] },
            { width: 800, height: 600, rates: [] }],
        rotation: 45, hdr: null, native: { width: 0, height: 0 }, mode: { width: 1920, height: 1080, rate: 60 },
    }).display
    assert.deepEqual(display.modes, [{ width: 1920, height: 1080, rates: [60] }])
    assert.equal(display.rotation, 0)
    assert.equal(display.hz, 60)
    assert.equal(display.hdrSupported, false)
    assert.equal(display.native, null)
})

test("modeTable lists resolutions largest first and marks the native one", () => {
    const table = logic.modeTable(parsedDell({}).display)
    assert.deepEqual(table.map(entry => entry.label), ["3840 × 2160 (recommended)", "2560 × 1440", "1920 × 1080"])
    assert.deepEqual(table.map(entry => entry.value), ["3840x2160", "2560x1440", "1920x1080"])
    assert.deepEqual(table[0].rates, [120, 60, 59, 24, 23])
    assert.equal(table[0].recommended, true)
    assert.deepEqual(logic.modeTable(null), [])
})

test("rateLabel writes a rate one below another on the list as NTSC", () => {
    const rates = [120, 119, 60, 59, 24, 23, 144]
    assert.equal(logic.rateLabel(59, rates), "59.94 Hz")
    assert.equal(logic.rateLabel(60, rates), "60 Hz")
    assert.equal(logic.rateLabel(23, rates), "23.98 Hz")
    assert.equal(logic.rateLabel(119, rates), "119.88 Hz")
    assert.equal(logic.rateLabel(144, rates), "144 Hz")
    assert.equal(logic.rateLabel(59, [59]), "59 Hz")
})

test("rateFor keeps the rate when the resolution offers it, otherwise takes the highest", () => {
    const entry = { rates: [120, 60, 59] }
    assert.equal(logic.rateFor(entry, 60), 60)
    assert.equal(logic.rateFor(entry, 144), 120)
    assert.equal(logic.rateFor(null, 60), 0)
})

test("modeLabel names a resolution and rate", () => {
    assert.equal(logic.modeLabel(3840, 2160, 59, [60, 59]), "3840 × 2160 at 59.94 Hz")
    assert.equal(logic.modeLabel(2560, 1440, 144, [144]), "2560 × 1440 at 144 Hz")
})

test("orientations and their labels", () => {
    assert.deepEqual(logic.orientations(), [
        { value: 0, label: "Landscape" }, { value: 90, label: "Portrait" },
        { value: 180, label: "Landscape (flipped)" }, { value: 270, label: "Portrait (flipped)" },
    ])
    assert.equal(logic.orientationLabel(90), "Portrait")
    assert.equal(logic.orientationLabel(45), "Landscape")
})

test("controlsFor shows the settings, HDR and the main display button only where they apply", () => {
    assert.deepEqual(logic.controlsFor(parsedDell({})), { settings: true, hdr: true, makeMain: false })
    assert.deepEqual(logic.controlsFor(parsedDell({ main: false, hdr: { supported: false, on: false } })),
        { settings: true, hdr: false, makeMain: true })
    assert.deepEqual(logic.controlsFor(parsedDell({ active: false })), { settings: false, hdr: false, makeMain: false })
    assert.deepEqual(logic.controlsFor(null), { settings: false, hdr: false, makeMain: false })
})

test("pendingState counts down to the deadline", () => {
    const pending = { id: "A", label: "x", deadline: 20000 }
    assert.deepEqual(logic.pendingState(pending, 5000), { active: true, seconds: 15, expired: false })
    assert.deepEqual(logic.pendingState(pending, 19100), { active: true, seconds: 1, expired: false })
    assert.deepEqual(logic.pendingState(pending, 20000), { active: true, seconds: 0, expired: true })
    assert.deepEqual(logic.pendingState(pending, 25000), { active: true, seconds: 0, expired: true })
    assert.deepEqual(logic.pendingState(null, 5000), { active: false, seconds: 0, expired: false })
})

test("iconShape draws the layout, and a question mark for anything else or an error", () => {
    assert.equal(logic.iconShape(extended, ""), "extend")
    assert.equal(logic.iconShape(mirrored, ""), "clone")
    assert.equal(logic.iconShape(one, ""), "single")
    assert.equal(logic.iconShape({ layout: "other", monitors: [] }, ""), "other")
    assert.equal(logic.iconShape(extended, "Couldn't read the displays"), "other")
    assert.equal(logic.iconShape(null, ""), "other")
})

test("iconFor gives an empty glyph when the icons are left to be drawn", () => {
    assert.equal(logic.iconFor(extended, { extend: "", clone: "", single: "", unknown: "" }, ""), "")
})

test("settingError names the change", () => {
    assert.equal(logic.settingError("2560 × 1440 at 144 Hz"), "Windows couldn't set 2560 × 1440 at 144 Hz")
})

test("displayOf finds a monitor's display settings in the state", () => {
    const monitor = parsedDell({})
    const state = { layout: "extend", monitors: [monitor, { ...lg, display: null }] }
    assert.equal(logic.displayOf(state, dell.id), monitor.display)
    assert.equal(logic.displayOf(state, lg.id), null)
    assert.equal(logic.displayOf(state, "GONE-1"), null)
    assert.equal(logic.displayOf(null, dell.id), null)
})

test("refusalIsQuiet is true only when the change had already ended", () => {
    assert.equal(logic.refusalIsQuiet('{"error":"No change is waiting for Keep on DELL S2725QS"}'), true)
    assert.equal(logic.refusalIsQuiet('{"error":"Another program has the display settings file open; try again"}'), false)
    assert.equal(logic.refusalIsQuiet(""), false)
    assert.equal(logic.refusalIsQuiet(undefined), false)
})

// Two monitors of the same model, which the helper lists in the reverse of where they sit, as on amnweb's desk
function twinDells(leftOn, rightOn) {
    const monitors = [
        { id: "DEL-B", name: "DELL U2723QE", connection: "DisplayPort", active: rightOn, main: false,
          position: rightOn ? { x: 2560, y: 0 } : null },
        { id: "DEL-A", name: "DELL U2723QE", connection: "DisplayPort", active: leftOn, main: true,
          position: leftOn ? { x: 0, y: 0 } : null },
    ]
    return logic.parseState(JSON.stringify({ layout: leftOn && rightOn ? "extend" : "single", monitors })).state
}

test("monitors go left to right as Windows' Display settings arranges them", () => {
    const state = twinDells(true, true)
    const order = logic.rememberOrder(state, [])
    assert.deepEqual(order, ["DEL-A", "DEL-B"])
    const arranged = logic.arrange(state, order)
    assert.deepEqual(arranged.monitors.map(monitor => monitor.id), ["DEL-A", "DEL-B"])
    assert.equal(logic.displayName(arranged, arranged.monitors[0]), "DELL U2723QE (1)")
    assert.equal(logic.displayName(arranged, arranged.monitors[1]), "DELL U2723QE (2)")
})

test("the order holds while only one monitor is on", () => {
    const order = logic.rememberOrder(twinDells(true, true), [])
    const rightOnly = twinDells(false, true)
    assert.deepEqual(logic.rememberOrder(rightOnly, order), order)
    const arranged = logic.arrange(rightOnly, logic.rememberOrder(rightOnly, order))
    assert.deepEqual(arranged.monitors.map(monitor => monitor.id), ["DEL-A", "DEL-B"])
    // The tile for the right monitor lights the right screen in its drawing
    const tile = logic.tiles(arranged).find(entry => entry.value === "only:DEL-B")
    assert.deepEqual(tile.screens, [false, true])
    assert.equal(tile.label, "2 only")
    assert.equal(tile.title, "DELL U2723QE (2) only")
})

test("a monitor that's off keeps its place among the others", () => {
    const three = on => logic.parseState(JSON.stringify({ layout: "extend", monitors: [
        { id: "L", name: "Left", active: true, position: { x: -1920, y: 0 } },
        { id: "M", name: "Middle", active: on, position: on ? { x: 0, y: 0 } : null },
        { id: "R", name: "Right", active: true, position: { x: 2560, y: 0 } },
    ] })).state
    const order = logic.rememberOrder(three(true), [])
    assert.deepEqual(order, ["L", "M", "R"])
    assert.deepEqual(logic.rememberOrder(three(false), order), ["L", "M", "R"])
    // Swapped in Windows' settings while the middle one is off: the two that are on trade places around it
    const swapped = logic.parseState(JSON.stringify({ layout: "extend", monitors: [
        { id: "L", name: "Left", active: true, position: { x: 2560, y: 0 } },
        { id: "M", name: "Middle", active: false },
        { id: "R", name: "Right", active: true, position: { x: -1920, y: 0 } },
    ] })).state
    assert.deepEqual(logic.rememberOrder(swapped, order), ["R", "M", "L"])
})

test("monitors the order doesn't know follow, on ones left to right", () => {
    const state = logic.parseState(JSON.stringify({ layout: "extend", monitors: [
        { id: "X", name: "X", active: false },
        { id: "B", name: "B", active: true, position: { x: 1920, y: 0 } },
        { id: "A", name: "A", active: true, position: { x: 0, y: 0 } },
    ] })).state
    assert.deepEqual(logic.arrange(state, []).monitors.map(monitor => monitor.id), ["A", "B", "X"])
    assert.deepEqual(logic.arrange(state, ["B"]).monitors.map(monitor => monitor.id), ["B", "A", "X"])
})

test("an alias replaces the monitor's name, and shows on its tile", () => {
    const state = logic.withAliases(logic.arrange(twinDells(true, true), ["DEL-A", "DEL-B"]),
        { "DEL-B": "  Desk  ", "DEL-A": 7 })
    assert.equal(logic.displayName(state, state.monitors[1]), "Desk")
    assert.equal(logic.displayName(state, state.monitors[0]), "DELL U2723QE (1)")
    const tile = logic.tiles(state).find(entry => entry.value === "only:DEL-B")
    assert.equal(tile.label, "Desk only")
    assert.equal(logic.label(state, "only:DEL-B"), "Desk only")
    assert.match(logic.cardTip(state, state.monitors[1]), /Monitor 2 from the left[\s\S]*Right-click to rename/)
    assert.equal(tile.monitor, "DEL-B")
})

test("a position that isn't two numbers is ignored", () => {
    const state = logic.parseState(JSON.stringify({ layout: "single", monitors: [
        { id: "A", name: "A", active: true, position: { x: "0", y: 0 } },
    ] })).state
    assert.equal(state.monitors[0].position, null)
})

test("parseAliases reads aliases.json, keeping only names", () => {
    assert.deepEqual(logic.parseAliases('{"A": " Desk ", "B": "", "C": 3, "D": "   "}'), { A: "Desk" })
    assert.deepEqual(logic.parseAliases("{ broken"), {})
    assert.deepEqual(logic.parseAliases(""), {})
    assert.deepEqual(logic.parseAliases('["A"]'), {})
})

test("setAlias sets a name, and an empty one removes it, without changing the old object", () => {
    const before = { A: "Desk" }
    assert.deepEqual(logic.setAlias(before, "B", "  Games "), { A: "Desk", B: "Games" })
    assert.deepEqual(logic.setAlias(before, "A", "   "), {})
    assert.deepEqual(before, { A: "Desk" })
    assert.deepEqual(logic.setAlias(null, "A", "Desk"), { A: "Desk" })
})

test("parseOrder reads order.json, and starts over from a broken one", () => {
    assert.deepEqual(logic.parseOrder('["A", "B"]\n'), ["A", "B"])
    assert.deepEqual(logic.parseOrder('["A", 3, ""]'), ["A"])
    assert.deepEqual(logic.parseOrder("{ broken"), [])
    assert.deepEqual(logic.parseOrder(""), [])
    assert.deepEqual(logic.parseOrder('{"A": 1}'), [])
})
