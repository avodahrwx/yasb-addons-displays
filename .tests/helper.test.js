// Runs displays.ps1 in Windows PowerShell 5.1, as the widget does. Only list and check run: check asks Windows
// whether a layout would work without switching, so these tests never blank the screens
const test = require("node:test")
const assert = require("node:assert/strict")
const path = require("node:path")
const { spawnSync } = require("node:child_process")
const fs = require("node:fs")
const os = require("node:os")

const logic = require(path.join(__dirname, "..", "displays-logic.js"))
const script = path.join(__dirname, "..", "displays.ps1")
const powershell = path.join(process.env.SystemRoot ?? "C:\\Windows", "System32", "WindowsPowerShell", "v1.0",
    "powershell.exe")
const skip = process.platform === "win32" ? false : "needs Windows"

// A pending file of the tests' own, so no test ever touches the user's
const pendingFile = path.join(os.tmpdir(), `displays-test-pending-${process.pid}.json`)

function run(...args) {
    return spawnSync(powershell, ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", script,
        "-PendingFile", pendingFile, ...args], { encoding: "utf8", timeout: 30000 })
}

function writePending(fields) {
    fs.writeFileSync(pendingFile, JSON.stringify({ token: "T-1", label: "Test", deadline: Date.now() + 15000,
        revert: ["check", "rotate", fields.id, "0"], ...fields }))
}

function clearPending() {
    fs.rmSync(pendingFile, { force: true })
}

function list() {
    const result = run("list")
    assert.equal(result.status, 0, result.stderr)
    const parsed = logic.parseState(result.stdout)
    assert.ok(parsed.ok, parsed.error)
    return parsed.state
}

test("list prints this PC's layout and monitors", { skip }, () => {
    const started = Date.now()
    const state = list()
    assert.ok(Date.now() - started < 5000, "took longer than 5 seconds")
    assert.ok(state.monitors.length > 0)
    assert.equal(new Set(state.monitors.map(monitor => monitor.id)).size, state.monitors.length, "ids are unique")
    for (const monitor of state.monitors) {
        assert.match(monitor.id, /^[A-Za-z0-9._&-]+$/)
        assert.notEqual(monitor.name, "")
    }
    assert.ok(state.monitors.some(monitor => monitor.active))
    assert.ok(state.monitors.filter(monitor => monitor.main).length <= 1)
    const handles = []
    for (const monitor of state.monitors) {
        if (monitor.active) {
            assert.ok(Number.isInteger(monitor.hmonitor) && monitor.hmonitor > 0, `${monitor.id} has no hmonitor`)
            handles.push(monitor.hmonitor)
        } else {
            assert.equal(monitor.hmonitor, 0, `${monitor.id} is off but has an hmonitor`)
        }
    }
    if (state.layout === "extend")
        assert.equal(new Set(handles).size, handles.length, "extended monitors have distinct hmonitors")
})

test("list gives each active monitor its mode, modes, rotation and HDR", { skip }, () => {
    const state = list()
    for (const monitor of state.monitors.filter(entry => entry.active)) {
        const display = monitor.display
        assert.ok(display, `${monitor.id} has no display settings`)
        assert.ok(display.modes.length > 0, `${monitor.id} lists no modes`)
        const entry = display.modes.find(mode => mode.width === display.width && mode.height === display.height)
        assert.ok(entry, `${monitor.id}'s mode ${display.width}x${display.height} isn't among its modes`)
        assert.ok(entry.rates.includes(display.rate), `${monitor.id}'s ${display.rate} Hz isn't offered at its resolution`)
        assert.ok(display.hz > 0)
        assert.ok([0, 90, 180, 270].includes(display.rotation))
        assert.equal(typeof display.hdrSupported, "boolean")
        assert.equal(typeof display.hdrOn, "boolean")
        assert.ok(display.native !== null, `${monitor.id} has no native resolution`)
        const areas = display.modes.map(mode => mode.width * mode.height)
        assert.deepEqual(areas, [...areas].sort((a, b) => b - a), "modes are largest first")
        assert.equal(new Set(display.modes.map(mode => `${mode.width}x${mode.height}`)).size, display.modes.length,
            "each resolution once")
    }
    for (const monitor of state.monitors.filter(entry => !entry.active))
        assert.equal(monitor.display, null)
})

test("check accepts every tile's layout and changes nothing", { skip }, () => {
    const before = list()
    const layouts = ["extend", "only:main", ...before.monitors.map(monitor => "only:" + monitor.id)]
    if (before.monitors.length > 1)
        layouts.push("custom:" + before.monitors.map(monitor => monitor.id).join(","))
    for (const layout of layouts) {
        const result = run("check", layout)
        assert.equal(result.status, 0, `${layout}: ${result.stderr}`)
    }
    assert.deepEqual(list(), before)
})

test("check refuses a monitor that isn't connected", { skip }, () => {
    const result = run("check", "only:NOT-A-MONITOR")
    assert.equal(result.status, 1)
    assert.equal(logic.errorText(result.stderr, ""), "No connected monitor has the id NOT-A-MONITOR")
})

test("check refuses a custom layout with no monitor", { skip }, () => {
    const result = run("check", "custom:,")
    assert.equal(result.status, 1)
    assert.equal(logic.errorText(result.stderr, ""), "custom:, names no monitor")
})

test("check accepts a custom layout that names a monitor twice", { skip }, () => {
    const id = list().monitors[0].id
    const result = run("check", `custom:${id},${id}`)
    assert.equal(result.status, 0, result.stderr)
})

test("set and check need a layout", { skip }, () => {
    const result = run("set")
    assert.equal(result.status, 1)
    assert.match(logic.errorText(result.stderr, ""), /^set needs a layout/)
})

test("check accepts every setting change on each active monitor and changes nothing", { skip }, () => {
    clearPending()
    const before = list()
    for (const monitor of before.monitors.filter(entry => entry.active)) {
        const display = monitor.display
        const other = display.modes[1] ?? display.modes[0]
        const changes = [
            ["mode", monitor.id, `${display.width}x${display.height}@${display.rate}`],
            ["mode", monitor.id, `${other.width}x${other.height}@${other.rates[0]}`],
            ["rotate", monitor.id, "90"],
            ["rotate", monitor.id, "0"],
            ["main", monitor.id],
        ]
        if (display.hdrSupported)
            changes.push(["hdr", monitor.id, display.hdrOn ? "off" : "on"])
        for (const change of changes) {
            const result = run("check", ...change)
            assert.equal(result.status, 0, `check ${change.join(" ")}: ${result.stderr}`)
        }
    }
    const restore = run("check", "restore")
    assert.equal(restore.status, 0, `check restore: ${restore.stderr}`)
    assert.deepEqual(list(), before)
})

test("check refuses a mode the monitor doesn't offer", { skip }, () => {
    const monitor = list().monitors.find(entry => entry.active)
    const result = run("check", "mode", monitor.id, "123x45@67")
    assert.equal(result.status, 1)
    assert.equal(logic.errorText(result.stderr, ""), `${monitor.name} has no 123x45 mode`)
})

test("check refuses values a change doesn't take", { skip }, () => {
    const id = list().monitors.find(entry => entry.active).id
    const cases = [
        [["mode", id, "big"], "mode needs WIDTHxHEIGHT@RATE, such as 2560x1440@144, not 'big'"],
        [["rotate", id, "45"], "rotate needs 0, 90, 180 or 270, not '45'"],
        [["hdr", id, "maybe"], "hdr needs on or off, not 'maybe'"],
        [["main"], "main needs a monitor id"],
        [["keep", "NOT-A-MONITOR"], "No connected monitor has the id NOT-A-MONITOR"],
    ]
    for (const [args, message] of cases) {
        const result = run("check", ...args)
        assert.equal(result.status, 1, args.join(" "))
        assert.equal(logic.errorText(result.stderr, ""), message)
    }
})

test("list reports no pending change without a pending file", { skip }, () => {
    clearPending()
    const result = run("list")
    assert.equal(result.status, 0, result.stderr)
    assert.equal(JSON.parse(result.stdout).pending, null)
})

test("list reports a pending change from the pending file", { skip }, () => {
    const id = list().monitors.find(entry => entry.active).id
    const deadline = Date.now() + 15000
    writePending({ id, label: "3840 × 2160 at 120 Hz", deadline })
    const result = run("list")
    clearPending()
    assert.equal(result.status, 0, result.stderr)
    assert.deepEqual(JSON.parse(result.stdout).pending, { id, label: "3840 × 2160 at 120 Hz", deadline })
})

test("list deletes a pending file long past its deadline without acting", { skip }, () => {
    const id = list().monitors.find(entry => entry.active).id
    writePending({ id, deadline: Date.now() - 60000 })
    const result = run("list")
    assert.equal(result.status, 0, result.stderr)
    assert.equal(JSON.parse(result.stdout).pending, null)
    assert.equal(fs.existsSync(pendingFile), false)
})

test("check keep and check revert are refused with nothing pending", { skip }, () => {
    clearPending()
    const monitor = list().monitors.find(entry => entry.active)
    for (const command of ["keep", "revert"]) {
        const result = run("check", command, monitor.id)
        assert.equal(result.status, 1, command)
        assert.equal(logic.errorText(result.stderr, ""), `No change is waiting for Keep on ${monitor.name}`)
    }
})

test("check keep and check revert are accepted for the pending monitor", { skip }, () => {
    const id = list().monitors.find(entry => entry.active).id
    writePending({ id })
    for (const command of ["keep", "revert"]) {
        const result = run("check", command, id)
        assert.equal(result.status, 0, `${command}: ${result.stderr}`)
    }
    assert.equal(fs.existsSync(pendingFile), true, "a check leaves the pending file alone")
    clearPending()
})

test("check mode is refused while a change is pending", { skip }, () => {
    const monitor = list().monitors.find(entry => entry.active)
    const display = monitor.display
    writePending({ id: monitor.id })
    const result = run("check", "mode", monitor.id, `${display.width}x${display.height}@${display.rate}`)
    clearPending()
    assert.equal(result.status, 1)
    assert.equal(logic.errorText(result.stderr, ""), "A change is already waiting for Keep")
})

test("watch runs the revert at the deadline and deletes the file", { skip }, () => {
    const id = list().monitors.find(entry => entry.active).id
    writePending({ id, token: "T-2", deadline: Date.now() + 1500 })
    const started = Date.now()
    const result = run("watch", "T-2")
    assert.equal(result.status, 0, result.stderr)
    assert.ok(Date.now() - started >= 1400, "watch waited for the deadline")
    assert.equal(fs.existsSync(pendingFile), false)
})

test("watch exits without acting when the file holds another token", { skip }, () => {
    const id = list().monitors.find(entry => entry.active).id
    writePending({ id, token: "T-3", deadline: Date.now() + 500 })
    const result = run("watch", "T-OTHER")
    assert.equal(result.status, 0, result.stderr)
    assert.equal(fs.existsSync(pendingFile), true)
    clearPending()
})
