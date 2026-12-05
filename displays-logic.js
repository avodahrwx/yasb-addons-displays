// The rules behind the Displays widget: reading the helper's output, the tiles, the Prefs entries, the right click's
// target, the bar icon and the tooltip. Plain JavaScript: QML imports it with `import "displays-logic.js" as Logic`,
// and Node loads it for the tests.

var LAYOUTS = ["extend", "clone", "single", "other"]
// The right click's pair until the user picks one in Prefs
var DEFAULT_FIRST = "extend"
var DEFAULT_SECOND = "only:main"

function isObject(value) {
    return value !== null && typeof value === "object" && !Array.isArray(value)
}

// The helper's output as { ok, state, error }. A state is { layout, monitors }, and each monitor
// { id, name, connection, active, main, hmonitor }; hmonitor is the monitor's Windows handle (HMONITOR) as a number,
// 0 when the monitor is off
function parseState(text) {
    var parsed
    try {
        parsed = JSON.parse(text)
    } catch (error) {
        return { ok: false, state: null, error: "The helper's output isn't JSON" }
    }
    if (!isObject(parsed))
        return { ok: false, state: null, error: "The helper's output isn't an object" }
    if (typeof parsed.error === "string")
        return { ok: false, state: null, error: parsed.error }
    if (LAYOUTS.indexOf(parsed.layout) < 0 || !Array.isArray(parsed.monitors))
        return { ok: false, state: null, error: "The helper's output has no layout or monitors" }
    var monitors = []
    for (var i = 0; i < parsed.monitors.length; i++) {
        var monitor = parsed.monitors[i]
        if (!isObject(monitor) || typeof monitor.id !== "string" || monitor.id === "")
            return { ok: false, state: null, error: "Monitor " + (i + 1) + " in the helper's output has no id" }
        monitors.push({
            id: monitor.id,
            name: typeof monitor.name === "string" && monitor.name !== "" ? monitor.name : "Monitor " + (i + 1),
            connection: typeof monitor.connection === "string" ? monitor.connection : "",
            active: monitor.active === true,
            main: monitor.main === true,
            hmonitor: typeof monitor.hmonitor === "number" && isFinite(monitor.hmonitor) ? monitor.hmonitor : 0,
        })
    }
    return { ok: true, state: { layout: parsed.layout, monitors: monitors }, error: "" }
}

// The message the helper wrote as {"error": "..."} in its error output, or fallback when there is none
function errorText(errorOutput, fallback) {
    var lines = String(errorOutput === undefined || errorOutput === null ? "" : errorOutput).split(/\r?\n/)
    for (var i = 0; i < lines.length; i++) {
        var line = lines[i].trim()
        if (line === "")
            continue
        try {
            var parsed = JSON.parse(line)
            if (isObject(parsed) && typeof parsed.error === "string")
                return parsed.error
        } catch (error) {
            // A line of PowerShell's own error text
        }
    }
    return fallback
}

function monitorsOf(state) {
    return isObject(state) && Array.isArray(state.monitors) ? state.monitors : []
}

function activeMonitors(state) {
    return monitorsOf(state).filter(function (monitor) { return monitor.active })
}

function indexOf(state, id) {
    var list = monitorsOf(state)
    for (var i = 0; i < list.length; i++) {
        if (list[i].id === id)
            return i
    }
    return -1
}

function find(state, id) {
    var index = indexOf(state, id)
    return index >= 0 ? monitorsOf(state)[index] : null
}

// The main display, or the first monitor that's on when none is marked
function mainMonitor(state) {
    var list = monitorsOf(state)
    for (var i = 0; i < list.length; i++) {
        if (list[i].main)
            return list[i]
    }
    var on = activeMonitors(state)
    return on.length > 0 ? on[0] : null
}

// The monitor's name, with its number when another connected monitor has the same name
function displayName(state, monitor) {
    var same = monitorsOf(state).filter(function (other) { return other.name === monitor.name }).length
    return same > 1 ? monitor.name + " (" + (indexOf(state, monitor.id) + 1) + ")" : monitor.name
}

// Under the monitor's name in the popup: its number, its connection, and whether it's the main display or off
function subtitle(state, monitor) {
    var parts = ["Monitor " + (indexOf(state, monitor.id) + 1)]
    if (monitor.connection !== "")
        parts.push(monitor.connection)
    if (!monitor.active)
        parts.push("Off")
    else if (monitor.main)
        parts.push("Main display")
    return parts.join(" · ")
}

// The layout in use as a tile's value: "extend" or "clone" with every monitor on, "only:ID" with one on, and ""
// for anything else, such as two of three monitors extended
function current(state) {
    var list = monitorsOf(state)
    var on = activeMonitors(state)
    if (on.length === 0)
        return ""
    if (state.layout === "single" && on.length === 1)
        return "only:" + on[0].id
    if (on.length === list.length && (state.layout === "extend" || state.layout === "clone"))
        return state.layout
    return ""
}

// The tiles in order: Extended, Mirrored, then one per monitor. Each is { value, label, screens }, where screens
// says for each monitor whether the tile's drawing lights it, and Mirrored draws a single screen. There are none
// with fewer than two monitors
function tiles(state) {
    var list = monitorsOf(state)
    if (list.length < 2)
        return []
    var result = [
        { value: "extend", label: "Extended", screens: list.map(function () { return true }) },
        { value: "clone", label: "Mirrored", screens: [true] },
    ]
    list.forEach(function (monitor) {
        result.push({
            value: "only:" + monitor.id,
            label: displayName(state, monitor) + " only",
            screens: list.map(function (other) { return other.id === monitor.id }),
        })
    })
    return result
}

// A layout value in words, for the tiles, Prefs and the tooltip
function label(state, value) {
    if (value === "extend")
        return "Extended"
    if (value === "clone")
        return "Mirrored"
    if (value === "only:main")
        return "Main display only"
    if (typeof value === "string" && value.indexOf("only:") === 0) {
        var monitor = find(state, value.slice(5))
        return monitor ? displayName(state, monitor) + " only" : "A monitor that isn't connected"
    }
    return "Custom layout"
}

// The layout in use in words, for the tooltip
function layoutName(state) {
    if (!isObject(state))
        return "Displays"
    var on = activeMonitors(state)
    if (state.layout === "extend")
        return "Extended"
    if (state.layout === "clone")
        return "Mirrored"
    if (state.layout === "single" && on.length === 1)
        return displayName(state, on[0]) + " only"
    return "Custom layout"
}

// "only:main" as the main display's own value; "" for a monitor that isn't connected or a value that's no layout
function resolve(state, value) {
    if (value === "extend" || value === "clone")
        return value
    if (value === "only:main") {
        var main = mainMonitor(state)
        return main ? "only:" + main.id : ""
    }
    if (typeof value === "string" && value.indexOf("only:") === 0)
        return find(state, value.slice(5)) ? value : ""
    return ""
}

// The two layouts the right click swaps between, from the saved values. When a saved value names a monitor that
// isn't connected, the default pair, with fellBack set
function swapPair(state, first, second) {
    var a = resolve(state, typeof first === "string" ? first : DEFAULT_FIRST)
    var b = resolve(state, typeof second === "string" ? second : DEFAULT_SECOND)
    if (a !== "" && b !== "")
        return { first: a, second: b, fellBack: false }
    return { first: resolve(state, DEFAULT_FIRST), second: resolve(state, DEFAULT_SECOND), fellBack: true }
}

// Where a right click goes: the second of the pair while the first is in use, otherwise the first. layout is ""
// when there's nowhere to go: one monitor, or a pair that only leads to the layout in use
function swapTarget(state, first, second) {
    if (monitorsOf(state).length < 2)
        return { layout: "", fellBack: false }
    var pair = swapPair(state, first, second)
    var now = current(state)
    var target = now === pair.first ? pair.second : pair.first
    return { layout: target === now ? "" : target, fellBack: pair.fellBack }
}

// The two Prefs entries for the right click's pair, each with a choice for every layout on offer now
function prefsItems(state) {
    var choices = [
        { value: "extend", label: "Extended" },
        { value: "clone", label: "Mirrored" },
        { value: "only:main", label: "Main display only" },
    ]
    monitorsOf(state).forEach(function (monitor) {
        choices.push({ value: "only:" + monitor.id, label: displayName(state, monitor) + " only" })
    })
    return [
        { label: "Right click switches between", key: "swapFirst", type: "choice", default: DEFAULT_FIRST,
          choices: choices },
        { label: "and", key: "swapSecond", type: "choice", default: DEFAULT_SECOND, choices: choices },
    ]
}

// A switch's layout: the monitors on once this one is turned on or off, extended. "" when none would be left on
function customLayout(state, id, on) {
    var ids = monitorsOf(state)
        .filter(function (monitor) { return monitor.id === id ? on : monitor.active })
        .map(function (monitor) { return monitor.id })
    return ids.length === 0 ? "" : "custom:" + ids.join(",")
}

// The bar's glyph for the state, from icons { extend, clone, single, unknown }; the plain one while an error shows
function iconFor(state, icons, error) {
    if (typeof error === "string" && error !== "")
        return icons.unknown
    if (!isObject(state))
        return icons.unknown
    if (state.layout === "extend")
        return icons.extend
    if (state.layout === "clone")
        return icons.clone
    if (state.layout === "single")
        return icons.single
    return icons.unknown
}

// The bar's tooltip: the layout in use, and what a right click does
function tooltip(state, swap) {
    var text = layoutName(state)
    if (swap.layout !== "")
        text += ". Right click: " + label(state, swap.layout)
    if (swap.fellBack)
        text += ". A monitor picked in Prefs isn't connected, so the right click uses Extended and the main display"
    return text
}

// The popup's line when a switch fails
function switchError(state, layout) {
    if (typeof layout === "string" && layout.indexOf("custom:") === 0)
        return "Windows couldn't turn that monitor on or off"
    return "Windows couldn't switch to " + label(state, layout)
}

if (typeof module !== "undefined")
    module.exports = { parseState, errorText, monitorsOf, activeMonitors, displayName, subtitle, current, tiles, label,
        layoutName, swapPair, swapTarget, prefsItems, customLayout, iconFor, tooltip, switchError }
