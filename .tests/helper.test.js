// Runs displays.ps1 in Windows PowerShell 5.1, as the widget does. list and check run: check asks Windows
// whether a layout would work without switching, so these tests never blank the screens. The tests also run
// revert and watch, only against their own pending files, whose reverts are check commands
const test = require("node:test")
const assert = require("node:assert/strict")
const path = require("node:path")
const { spawn, spawnSync } = require("node:child_process")
const fs = require("node:fs")
const os = require("node:os")

const logic = require(path.join(__dirname, "..", "displays-logic.js"))
const script = path.join(__dirname, "..", "displays.ps1")
const powershell = path.join(process.env.SystemRoot ?? "C:\\Windows", "System32", "WindowsPowerShell", "v1.0",
    "powershell.exe")
const skip = process.platform === "win32" ? false : "needs Windows"

// A pending file of the tests' own, in a folder of their own (the helper logs next to it), so no test ever touches
// the user's
const testFolder = path.join(os.tmpdir(), `displays-test-${process.pid}`)
fs.mkdirSync(testFolder, { recursive: true })
const pendingFile = path.join(testFolder, "pending.json")
const logFile = path.join(testFolder, "avodahrwx.displays.log")
test.after(() => fs.rmSync(testFolder, { recursive: true, force: true }))

const helperArgs = ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", script,
    "-PendingFile", pendingFile]

function run(...args) {
    return spawnSync(powershell, [...helperArgs, ...args], { encoding: "utf8", timeout: 30000 })
}

// Runs PowerShell in the background; resolves with its exit status and output when it ends
function start(args) {
    const child = spawn(powershell, args, { stdio: ["ignore", "pipe", "pipe"] })
    let stdout = ""
    let stderr = ""
    child.stdout.on("data", chunk => { stdout += chunk })
    child.stderr.on("data", chunk => { stderr += chunk })
    return new Promise(resolve => child.on("close", status => resolve({ status, stdout, stderr })))
}

function writePending(fields) {
    fs.writeFileSync(pendingFile, JSON.stringify({ token: "T-1", label: "Test", deadline: Date.now() + 15000,
        revert: ["check", "rotate", fields.id, "0"], ...fields }))
}

function clearPending() {
    fs.rmSync(pendingFile, { force: true })
}

function readLog() {
    return fs.existsSync(logFile) ? fs.readFileSync(logFile, "utf8") : ""
}

// The pending file's folder holds nothing left over from a claim or a write
function assertNoLeftovers() {
    const left = fs.readdirSync(testFolder).filter(name => /\.(claimed|tmp)$/.test(name))
    assert.deepEqual(left, [])
}

// A PowerShell script in the test folder that first defines the named functions of displays.ps1, taken from its
// syntax tree, and the variables they read, so one piece of the helper runs on its own against test files. Returns
// the script's path
function scriptWith(name, functions, body, paths = {}) {
    const file = path.join(testFolder, `${name}.ps1`)
    const pending = paths.pending ?? pendingFile
    const log = paths.log ?? logFile
    fs.writeFileSync(file, [
        "Set-StrictMode -Version Latest",
        "$ErrorActionPreference = 'Stop'",
        "$tokens = $null; $errors = $null",
        `$ast = [System.Management.Automation.Language.Parser]::ParseFile('${script}', [ref]$tokens, [ref]$errors)`,
        `$wanted = @(${functions.map(entry => `'${entry}'`).join(", ")})`,
        "$found = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)",
        "foreach ($definition in $found) { if ($wanted -contains $definition.Name) { . ([scriptblock]::Create($definition.Extent.Text)) } }",
        `$pendingPath = '${pending}'`,
        `$logPath = '${log}'`,
        "function Wait-Until([long] $At) { while ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() -lt $At) { Start-Sleep -Milliseconds 5 } }",
        body,
    ].join("\n"))
    return file
}

function scriptArgs(file) {
    return ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", file]
}

const fileFunctions = ["Get-Now", "Write-Log", "Test-Number", "ConvertTo-Pending", "Read-PendingFile", "Write-Pending",
    "Claim-Pending"]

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

test("list puts back a change long past its deadline whose timer is gone", { skip }, () => {
    const id = list().monitors.find(entry => entry.active).id
    fs.rmSync(logFile, { force: true })
    writePending({ id, deadline: Date.now() - 40000, watcherPid: 999999, watcherStart: 0 })
    const result = run("list")
    assert.equal(result.status, 0, result.stderr)
    assert.equal(JSON.parse(result.stdout).pending, null)
    assert.equal(fs.existsSync(pendingFile), false)
    assert.match(readLog(), /Put back a stale pending change/)
    assert.doesNotMatch(readLog(), /couldn't/i)
    assertNoLeftovers()
})

test("list keeps reporting a change past its deadline while its timer runs", { skip }, () => {
    const id = list().monitors.find(entry => entry.active).id
    // This test process stands in for the timer: its id and start time, the way the helper records them
    const startTime = spawnSync(powershell, ["-NoProfile", "-NonInteractive", "-Command",
        `(Get-Process -Id ${process.pid}).StartTime.ToFileTimeUtc()`], { encoding: "utf8" }).stdout.trim()
    assert.match(startTime, /^\d+$/)
    const deadline = Date.now() - 40000
    // The start time goes in as written: it's past what a JavaScript number holds exactly
    fs.writeFileSync(pendingFile, JSON.stringify({ token: "T-L", id, label: "Test", deadline,
        revert: ["check", "rotate", id, "0"], watcherPid: process.pid, watcherStart: "START" })
        .replace('"START"', startTime))
    const result = run("list")
    const present = fs.existsSync(pendingFile)
    clearPending()
    assert.equal(result.status, 0, result.stderr)
    assert.deepEqual(JSON.parse(result.stdout).pending, { id, label: "Test", deadline })
    assert.equal(present, true)
})

test("list doesn't throw on a malformed pending file", { skip }, () => {
    fs.writeFileSync(pendingFile, '{"token":"T"}')
    const result = run("list")
    const present = fs.existsSync(pendingFile)
    assert.equal(result.status, 0, result.stderr)
    assert.equal(JSON.parse(result.stdout).pending, null)
    assert.equal(present, true, "a fresh malformed file stays, in case it's being written")
    clearPending()
})

test("list moves a malformed pending file a minute old aside", { skip }, () => {
    fs.rmSync(`${pendingFile}.bad`, { force: true })
    fs.writeFileSync(pendingFile, '{"token":"T"}')
    const old = new Date(Date.now() - 120000)
    fs.utimesSync(pendingFile, old, old)
    const result = run("list")
    assert.equal(result.status, 0, result.stderr)
    assert.equal(JSON.parse(result.stdout).pending, null)
    assert.equal(fs.existsSync(pendingFile), false)
    assert.equal(fs.readFileSync(`${pendingFile}.bad`, "utf8"), '{"token":"T"}')
    assert.match(readLog(), /Moved a malformed pending file aside/)
    fs.rmSync(`${pendingFile}.bad`, { force: true })
})

test("check of a layout or the main display is refused while a change is pending", { skip }, () => {
    const id = list().monitors.find(entry => entry.active).id
    writePending({ id })
    const results = [run("check", "extend"), run("check", `only:${id}`), run("check", "main", id)]
    clearPending()
    for (const result of results) {
        assert.equal(result.status, 1)
        assert.equal(logic.errorText(result.stderr, ""), "A change is already waiting for Keep")
    }
})

test("revert claims a pending change and runs its revert", { skip }, () => {
    // Safe only because the file's revert is a check command: the claimed change is put back by asking Windows
    const id = list().monitors.find(entry => entry.active).id
    writePending({ id, token: "T-R" })
    const result = run("revert", id)
    assert.equal(result.status, 0, result.stderr)
    assert.equal(fs.existsSync(pendingFile), false)
    assert.equal(JSON.parse(result.stdout).pending, null)
    assertNoLeftovers()
})

test("two timers on one change: exactly one puts it back", { skip }, async () => {
    const id = list().monitors.find(entry => entry.active).id
    fs.rmSync(logFile, { force: true })
    writePending({ id, token: "T-W", deadline: Date.now() + 2500 })
    const results = await Promise.all([start([...helperArgs, "watch", "T-W"]), start([...helperArgs, "watch", "T-W"])])
    for (const result of results)
        assert.equal(result.status, 0, result.stderr)
    assert.equal(fs.existsSync(pendingFile), false)
    const log = readLog()
    assert.doesNotMatch(log, /couldn't/i)
    assert.equal((log.match(/The timer put back/g) ?? []).length, 1, log)
    assertNoLeftovers()
})

test("a briefly locked pending file doesn't disarm the timer", { skip }, async () => {
    const id = list().monitors.find(entry => entry.active).id
    fs.rmSync(logFile, { force: true })
    const deadline = Date.now() + 2500
    writePending({ id, token: "T-K", deadline })
    // Another program holds the file, shared with no one, for 2.5 seconds across the deadline
    const locker = start(["-NoProfile", "-NonInteractive", "-Command",
        `while ($true) { try { $s = [IO.File]::Open('${pendingFile}', 'Open', 'Read', 'None'); break } ` +
        `catch { Start-Sleep -Milliseconds 20 } }; [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds(); ` +
        `Start-Sleep -Milliseconds 2500; $s.Close()`])
    const watcher = start([...helperArgs, "watch", "T-K"])
    const [held, result] = await Promise.all([locker, watcher])
    assert.ok(Number(held.stdout.trim()) < deadline, `the lock came before the deadline: ${held.stdout}`)
    assert.equal(result.status, 0, result.stderr)
    assert.ok(Date.now() <= deadline + 4000, "the timer finished within 4 seconds of the deadline")
    assert.equal(fs.existsSync(pendingFile), false)
    assert.match(readLog(), /The timer put back/)
    assert.doesNotMatch(readLog(), /couldn't/i)
    assertNoLeftovers()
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

test("the pending file is written once, whole, and a second write fails", { skip }, () => {
    clearPending()
    const file = scriptWith("write-once", fileFunctions, [
        "$first = [ordered]@{ token = 'T-A'; id = 'M'; label = 'First'; deadline = [long]1234; revert = @('check', 'rotate', 'M', '0')",
        "    watcherPid = 11; watcherStart = [long]22 }",
        "Write-Pending $first",
        "$second = [ordered]@{ token = 'T-B'; id = 'M'; label = 'Second'; deadline = [long]5678; revert = @('check', 'rotate', 'M', '90')",
        "    watcherPid = 33; watcherStart = [long]44 }",
        "$message = ''",
        "try { Write-Pending $second } catch { $message = $_.Exception.Message }",
        "$read = Read-PendingFile $pendingPath",
        "$other = Claim-Pending 'T-OTHER'",
        "$stayed = Test-Path -LiteralPath $pendingPath",
        "$claimed = Claim-Pending 'T-A'",
        "[ordered]@{ message = $message; status = $read.Status; pending = $read.Pending; other = $null -eq $other",
        "    stayed = $stayed; claimed = $claimed.token; gone = -not (Test-Path -LiteralPath $pendingPath) } | ConvertTo-Json -Compress -Depth 4",
    ].join("\n"))
    const result = spawnSync(powershell, scriptArgs(file), { encoding: "utf8", timeout: 30000 })
    assert.equal(result.status, 0, result.stderr)
    const output = JSON.parse(result.stdout)
    assert.equal(output.message, "A change is already waiting for Keep")
    assert.equal(output.status, "ok")
    assert.deepEqual(output.pending, { token: "T-A", id: "M", label: "First", deadline: 1234,
        revert: ["check", "rotate", "M", "0"], watcherPid: 11, watcherStart: 22 })
    assert.equal(output.other, true, "a claim with another token takes nothing")
    assert.equal(output.stayed, true)
    assert.equal(output.claimed, "T-A")
    assert.equal(output.gone, true)
    assertNoLeftovers()
})

test("a change is recorded once, after its timer starts, with the timer's process", { skip }, () => {
    clearPending()
    // A stand-in timer that only sleeps, so nothing reverts
    const file = scriptWith("start-pending", [...fileFunctions, "Start-Pending"], [
        "$keepMilliseconds = 15000",
        "$powershell = Join-Path $env:SystemRoot 'System32\\WindowsPowerShell\\v1.0\\powershell.exe'",
        "function Start-Watch([string] $Token) {",
        "    Start-Process -FilePath $powershell -ArgumentList @('-NoProfile', '-Command', 'Start-Sleep -Seconds 3') -WindowStyle Hidden -PassThru",
        "}",
        "$monitor = [pscustomobject]@{ Id = 'M' }",
        "$before = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()",
        "$token = Start-Pending $monitor 'Label' @('check', 'rotate', 'M', '0')",
        "$read = Read-PendingFile $pendingPath",
        "$process = Get-Process -Id $read.Pending.watcherPid",
        "$message = ''",
        "try { $null = Start-Pending $monitor 'Again' @('check', 'rotate', 'M', '90') } catch { $message = $_.Exception.Message }",
        "[ordered]@{ token = $token; status = $read.Status; fileToken = $read.Pending.token; label = $read.Pending.label",
        "    startMatches = $process.StartTime.ToFileTimeUtc() -eq $read.Pending.watcherStart",
        "    deadlineOk = $read.Pending.deadline -ge $before + 15000; message = $message } | ConvertTo-Json -Compress",
    ].join("\n"))
    const result = spawnSync(powershell, scriptArgs(file), { encoding: "utf8", timeout: 30000 })
    clearPending()
    assert.equal(result.status, 0, result.stderr)
    const output = JSON.parse(result.stdout)
    assert.equal(output.status, "ok")
    assert.equal(output.fileToken, output.token)
    assert.equal(output.label, "Label")
    assert.equal(output.startMatches, true)
    assert.equal(output.deadlineOk, true)
    assert.equal(output.message, "A change is already waiting for Keep")
    assertNoLeftovers()
})

test("of two changes recorded at the same moment, exactly one is written", { skip }, async () => {
    clearPending()
    const at = Date.now() + 2500
    const writers = ["T-X", "T-Y"].map(token => scriptWith(`write-${token}`, fileFunctions, [
        `$pending = [ordered]@{ token = '${token}'; id = 'M'; label = '${token}'; deadline = [long]1; revert = @('check', 'rotate', 'M', '0')`,
        "    watcherPid = 1; watcherStart = [long]1 }",
        `Wait-Until ${at}`,
        "try { Write-Pending $pending; 'won' } catch { 'lost: ' + $_.Exception.Message }",
    ].join("\n")))
    const results = await Promise.all(writers.map(file => start(scriptArgs(file))))
    const outputs = results.map(result => result.stdout.trim())
    assert.deepEqual(outputs.filter(output => output === "won").length, 1, outputs.join(" | "))
    assert.ok(outputs.includes("lost: A change is already waiting for Keep"), outputs.join(" | "))
    const winner = outputs[0] === "won" ? "T-X" : "T-Y"
    assert.equal(JSON.parse(fs.readFileSync(pendingFile, "utf8")).token, winner)
    clearPending()
    assertNoLeftovers()
})

test("a reader never sees the pending file missing or half written once it's there", { skip }, async () => {
    clearPending()
    const at = Date.now() + 2500
    // The reader reads as fast as it can for 3 seconds and notes each change of what it saw
    const reader = scriptWith("reader", fileFunctions, [
        `Wait-Until ${at - 500}`,
        "$seen = [Collections.Generic.List[string]]::new()",
        `while ([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() -lt ${at + 2500}) {`,
        "    $status = (Read-PendingFile $pendingPath).Status",
        "    if ($seen.Count -eq 0 -or $seen[$seen.Count - 1] -ne $status) { $seen.Add($status) }",
        "}",
        "$seen -join ','",
    ].join("\n"))
    const writer = scriptWith("writer", fileFunctions, [
        "$pending = [ordered]@{ token = 'T-RW'; id = 'M'; label = 'Reader'; deadline = [long]1; revert = @('check', 'rotate', 'M', '0')",
        "    watcherPid = 1; watcherStart = [long]1 }",
        `Wait-Until ${at}`,
        "Write-Pending $pending",
    ].join("\n"))
    const [read, written] = await Promise.all([start(scriptArgs(reader)), start(scriptArgs(writer))])
    assert.equal(written.status, 0, written.stderr)
    assert.equal(read.status, 0, read.stderr)
    assert.equal(read.stdout.trim(), "none,ok")
    clearPending()
    assertNoLeftovers()
})

test("log lines written by several processes at once are all kept", { skip }, async () => {
    const log = path.join(testFolder, "concurrent.log")
    fs.rmSync(log, { force: true })
    const at = Date.now() + 2500
    const writers = ["A", "B", "C", "D"].map(tag => scriptWith(`log-${tag}`, ["Write-Log"], [
        `Wait-Until ${at}`,
        `for ($i = 0; $i -lt 10; $i++) { Write-Log 'line ${tag}' }`,
    ].join("\n"), { log }))
    const results = await Promise.all(writers.map(file => start(scriptArgs(file))))
    for (const result of results)
        assert.equal(result.status, 0, result.stderr)
    const lines = fs.readFileSync(log, "utf8").split("\n").filter(line => line !== "")
    assert.equal(lines.length, 40)
    for (const tag of ["A", "B", "C", "D"])
        assert.equal(lines.filter(line => line.endsWith(`line ${tag}`)).length, 10, tag)
    fs.rmSync(log, { force: true })
})

test("the timer waits for its file to be written after it starts", { skip }, async () => {
    clearPending()
    const id = list().monitors.find(entry => entry.active).id
    fs.rmSync(logFile, { force: true })
    const watcher = start([...helperArgs, "watch", "T-LATE"])
    await new Promise(resolve => setTimeout(resolve, 1500))
    writePending({ id, token: "T-LATE", deadline: Date.now() + 1500 })
    const result = await watcher
    assert.equal(result.status, 0, result.stderr)
    assert.equal(fs.existsSync(pendingFile), false)
    assert.match(readLog(), /The timer put back/)
    assert.doesNotMatch(readLog(), /couldn't/i)
})

test("a timer whose file never appears exits after about 10 seconds", { skip }, async () => {
    clearPending()
    fs.rmSync(logFile, { force: true })
    const started = Date.now()
    const result = await start([...helperArgs, "watch", "T-NEVER"])
    const elapsed = Date.now() - started
    assert.equal(result.status, 0, result.stderr)
    assert.ok(elapsed >= 9500 && elapsed < 16000, `exited after ${elapsed} ms`)
    assert.equal(readLog(), "")
})

test("the timer puts a change back 15 seconds after reading it, even with a far deadline", { skip }, async () => {
    // A deadline an hour ahead stands in for the clock having been set back
    const id = list().monitors.find(entry => entry.active).id
    fs.rmSync(logFile, { force: true })
    writePending({ id, token: "T-CLOCK", deadline: Date.now() + 3600000 })
    const started = Date.now()
    const result = await start([...helperArgs, "watch", "T-CLOCK"])
    const elapsed = Date.now() - started
    assert.equal(result.status, 0, result.stderr)
    assert.ok(elapsed >= 14500 && elapsed < 22000, `put back after ${elapsed} ms`)
    assert.equal(fs.existsSync(pendingFile), false)
    assert.match(readLog(), /The timer put back/)
})

test("list puts back a change 2 seconds past its deadline whose recorded timer is gone", { skip }, () => {
    const id = list().monitors.find(entry => entry.active).id
    fs.rmSync(logFile, { force: true })
    writePending({ id, deadline: Date.now() - 3000, watcherPid: 999999, watcherStart: 0 })
    const result = run("list")
    assert.equal(result.status, 0, result.stderr)
    assert.equal(JSON.parse(result.stdout).pending, null)
    assert.equal(fs.existsSync(pendingFile), false)
    assert.match(readLog(), /Put back a stale pending change/)
})

test("a change with no timer recorded stays pending until 30 seconds past its deadline", { skip }, () => {
    const id = list().monitors.find(entry => entry.active).id
    const deadline = Date.now() - 3000
    writePending({ id, deadline })
    const result = run("list")
    const present = fs.existsSync(pendingFile)
    clearPending()
    assert.equal(result.status, 0, result.stderr)
    assert.deepEqual(JSON.parse(result.stdout).pending, { id, label: "Test", deadline })
    assert.equal(present, true)
})

test("a stale revert that fails for a monitor that's gone only logs", { skip }, () => {
    fs.rmSync(logFile, { force: true })
    writePending({ id: "NOT-A-MONITOR", deadline: Date.now() - 40000, watcherPid: 999999, watcherStart: 0 })
    const result = run("list")
    assert.equal(result.status, 0, result.stderr)
    assert.equal(JSON.parse(result.stdout).pending, null)
    assert.equal(fs.existsSync(pendingFile), false)
    const log = readLog()
    assert.match(log, /Couldn't put back the pending change/)
    assert.match(log, /isn't connected and on, so the saved configuration wasn't restored/)
    assert.doesNotMatch(log, /Returned every display/)
})

test("revert and check keep report a pending file another program holds", { skip }, async () => {
    const id = list().monitors.find(entry => entry.active).id
    writePending({ id, token: "T-HELD" })
    const locker = start(["-NoProfile", "-NonInteractive", "-Command",
        `$s = [IO.File]::Open('${pendingFile}', 'Open', 'Read', 'None'); Start-Sleep -Milliseconds 7000; $s.Close()`])
    // Wait until the file can't be opened
    const until = Date.now() + 10000
    while (Date.now() < until) {
        try { fs.readFileSync(pendingFile) } catch { break }
        await new Promise(resolve => setTimeout(resolve, 20))
    }
    const results = [run("revert", id), run("check", "keep", id)]
    await locker
    const present = fs.existsSync(pendingFile)
    clearPending()
    for (const result of results) {
        assert.equal(result.status, 1)
        assert.equal(logic.errorText(result.stderr, ""), "Another program has the display settings file open; try again")
    }
    assert.equal(present, true, "nothing took the change")
})

test("watch exits without acting when the file holds another token", { skip }, () => {
    const id = list().monitors.find(entry => entry.active).id
    writePending({ id, token: "T-3", deadline: Date.now() + 500 })
    const result = run("watch", "T-OTHER")
    assert.equal(result.status, 0, result.stderr)
    assert.equal(fs.existsSync(pendingFile), true)
    clearPending()
})
