pragma Singleton

import QtQuick
import Yasb
import "displays-logic.js" as Logic

// The display state every Displays widget shows, and the one helper run that reads and changes it. A singleton, so
// the widgets on every bar share one state, one helper, and one pending change with its countdown, which outlast a
// popup closing or a bar being rebuilt
QtObject {
    id: displays

    // The last state the helper read: { layout, monitors }, or null before the first one
    property var state: null
    // A short line for the popup after a run failed, "" after one that worked
    property string error: ""
    readonly property bool busy: runner.running
    // The running (or last) job: its helper arguments, the popup's line if it fails, for a resolution, refresh
    // rate or rotation change the words that name it while it waits for Keep, and the arguments that put it back
    property var job: ({ args: [], fail: "", pendingLabel: "", revertArgs: [] })
    // The jobs that run, in order, once the helper is free. Always reassigned, never changed in place, so bindings
    // that read it re-evaluate
    property var queue: []
    // True while the helper changes something (a layout or a setting), not while it only reads
    readonly property bool switchRunning: runner.running && job.args.length > 0 && job.args[0] !== "list"
    // True when a new change may be requested: none is waiting for Keep, running, or queued. Keep and Revert are
    // exempt and always queue
    readonly property bool canChange: pending === null && !switchRunning
        && !queue.some(queued => queued.args[0] !== "list")
    // A change waiting for Keep: { id, label, deadline, revertArgs }, or null
    property var pending: null
    // How many Displays popups are open, across every bar, so a change shows Keep and Revert in one popup only
    property int openPopups: 0
    // The time, kept current each second while a change is pending, for the countdown
    property double now: Date.now()
    readonly property var countdown: Logic.pendingState(pending, now)
    // Each monitor card's Display settings section, open or closed, by monitor id, for as long as YASB runs
    property var openSections: ({})

    // Windows PowerShell by its full path, so a program named powershell.exe elsewhere on PATH is never run
    readonly property string powershell: (Environment.value("SystemRoot") || "C:\\Windows")
        + "\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"
    readonly property string script: decodeURIComponent(String(Qt.resolvedUrl("displays.ps1"))
        .replace(/^file:\/\/\//, "")).replace(/\//g, "\\")

    function makeJob(args: var, fail: string, pendingLabel: string, revertArgs: var): var {
        return { args: args, fail: fail, pendingLabel: pendingLabel, revertArgs: revertArgs }
    }

    // A job that puts a change back (a revert or a put-back), so its own failure falls back to Windows' saved
    // configuration
    function makePutBack(args: var, fail: string): var {
        const putBack = makeJob(args, fail, "", [])
        putBack.putBack = true
        return putBack
    }

    // What the monitor shows now, or null if it is off or unknown
    function displayOf(id: string): var {
        const found = Logic.monitorsOf(state).filter(monitor => monitor.id === id)
        return found.length > 0 ? found[0].display : null
    }

    function start(started: var) {
        job = started
        runner.command = [powershell, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", script]
            .concat(started.args)
        runner.run()
    }

    // Runs a job now, or at the end of the queue once the helper is free. No job is ever dropped
    function run(wanted: var) {
        if (runner.running) {
            queue = queue.concat([wanted])
            return
        }
        start(wanted)
    }

    // Reads the state again, once the helper is free. Every job prints the state, so a read behind another job
    // would be redundant
    function refresh() {
        if (runner.running) {
            if (queue.length === 0)
                queue = [makeJob(["list"], "", "", [])]
            return
        }
        start(makeJob(["list"], "", "", []))
    }

    // Switches to a layout: extend, clone, only:ID, only:main or custom:ID,ID,...
    function apply(layout: string) {
        if (layout === "" || !canChange)
            return
        run(makeJob(["set", layout], Logic.switchError(state, layout), "", []))
    }

    // Resolution and refresh rate, until Keep; label names it, such as "2560 × 1440 at 144 Hz". Revert goes back to
    // the mode the monitor shows now
    function setMode(id: string, width: int, height: int, rate: int, label: string) {
        if (!canChange)
            return
        const display = displayOf(id)
        if (!display)
            return
        run(makeJob(["mode", id, width + "x" + height + "@" + rate], Logic.settingError(label), label,
            ["mode", id, display.width + "x" + display.height + "@" + display.rate]))
    }

    // Orientation in degrees, until Keep; label names it, such as "Portrait". Revert goes back to the rotation the
    // monitor has now
    function setRotation(id: string, degrees: int, label: string) {
        if (!canChange)
            return
        const display = displayOf(id)
        if (!display)
            return
        run(makeJob(["rotate", id, String(degrees)], Logic.settingError(label), label,
            ["rotate", id, String(display.rotation)]))
    }

    // name is the monitor's name, for the error line
    function setHdr(id: string, on: bool, name: string) {
        if (canChange)
            run(makeJob(["hdr", id, on ? "on" : "off"],
                on ? qsTr("Windows couldn't turn HDR on for %1").arg(name)
                   : qsTr("Windows couldn't turn HDR off for %1").arg(name), "", []))
    }

    function makeMain(id: string, name: string) {
        if (canChange)
            run(makeJob(["main", id], qsTr("Windows couldn't make %1 the main display").arg(name), "", []))
    }

    // Saves the pending change
    function keep() {
        if (pending === null)
            return
        const id = pending.id
        pending = null
        run(makeJob(["keep", id], qsTr("Windows couldn't save the display settings"), "", []))
    }

    // Puts the monitor back to what it had before the pending change. The helper's mode and rotate apply without
    // saving, so nothing new is saved
    function revert() {
        if (pending === null)
            return
        const back = pending.revertArgs
        pending = null
        run(makePutBack(back, qsTr("Windows couldn't put back the saved display settings")))
    }

    function setSectionOpen(id: string, open: bool) {
        const sections = Object.assign({}, openSections)
        sections[id] = open
        openSections = sections
    }

    // Starts the first queued job, if any
    function next() {
        if (queue.length === 0)
            return
        const first = queue[0]
        queue = queue.slice(1)
        start(first)
    }

    // After a put-back failed: return to the configuration Windows has saved, then read what's really on. A failing
    // restore only reads
    function fallBack(failed: var) {
        const jobs = []
        if (failed.args[0] !== "restore")
            jobs.push(makeJob(["restore"], qsTr("Windows couldn't put back the saved display settings"), "", []))
        jobs.push(makeJob(["list"], "", "", []))
        jobs.forEach(recovery => recovery.keepError = true)
        queue = queue.concat(jobs)
    }

    // After a change failed or its output couldn't be read: a timeout doesn't prove Windows didn't apply a mode or
    // rotation, so queue its revertArgs (the helper applies them without saving; restoring the current mode is
    // harmless if nothing changed), then a read so the popup shows what's really on
    function recover(failed: var) {
        const jobs = []
        if (failed.revertArgs.length > 0)
            jobs.push(makePutBack(failed.revertArgs, qsTr("Windows couldn't put back the display settings")))
        jobs.push(makeJob(["list"], "", "", []))
        // These jobs keep the failed change's error line showing; only a later job of the user's clears it
        jobs.forEach(recovery => recovery.keepError = true)
        queue = queue.concat(jobs)
    }

    // The job's helper run failed or printed nothing readable
    function failed(done: var) {
        if (done.args.length === 0 || done.args[0] === "list") {
            error = qsTr("Couldn't read the displays")
            return
        }
        error = done.fail
        if (done.putBack === true || done.args[0] === "restore")
            fallBack(done)
        else
            recover(done)
    }

    property Process helper: Process {
        id: runner

        shell: false
        timeout: 15000
        encoding: "utf-8"
        onFinished: {
            const done = displays.job
            const parsed = Logic.parseState(runner.output)
            if (parsed.ok) {
                displays.state = parsed.state
                if (done.keepError !== true)
                    displays.error = ""
                // An HDR mode set can finish after the helper returns, so read once more
                if (done.args.length > 0 && done.args[0] === "hdr")
                    displays.queue = [displays.makeJob(["list"], "", "", [])].concat(displays.queue)
                if (done.pendingLabel !== "") {
                    displays.now = Date.now()
                    displays.pending = { id: done.args[1], label: done.pendingLabel,
                        deadline: Date.now() + Logic.KEEP_SECONDS * 1000, revertArgs: done.revertArgs }
                }
            } else {
                console.warn("Displays: " + parsed.error)
                displays.failed(done)
            }
            displays.next()
        }
        onFailed: reason => {
            const done = displays.job
            console.warn("Displays: " + Logic.errorText(runner.errorOutput, reason))
            displays.failed(done)
            displays.next()
        }
    }

    // Counts down a pending change each second, and puts it back when time runs out
    property Timer ticker: Timer {
        interval: 1000
        repeat: true
        triggeredOnStart: true
        running: displays.pending !== null
        onTriggered: {
            displays.now = Date.now()
            if (displays.countdown.expired)
                displays.revert()
        }
    }

    // A switch adds or removes screens, and so does plugging a monitor in or out
    property Connections screens: Connections {
        target: Qt.application
        function onScreensChanged() {
            displays.refresh()
        }
    }

    Component.onCompleted: refresh()
}
