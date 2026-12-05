pragma Singleton

import QtQuick
import Yasb
import "displays-logic.js" as Logic

// The display state every Displays widget shows, and the one helper run that reads and switches it. A singleton, so
// the widgets on every bar share one state and one helper
QtObject {
    id: displays

    // The last state the helper read: { layout, monitors }, or null before the first one
    property var state: null
    // A short line for the popup after a run failed, "" after one that worked
    property string error: ""
    readonly property bool busy: runner.running
    // What runs once the helper is free: "list", a layout to switch to, or ""
    property string queued: ""
    // The layout the running switch goes to, or "" while the helper only reads
    property string switching: ""
    // True while a switch (not a read) is running
    readonly property bool switchRunning: runner.running && switching !== ""

    // Windows PowerShell by its full path, so a program named powershell.exe elsewhere on PATH is never run
    readonly property string powershell: (Environment.value("SystemRoot") || "C:\\Windows")
        + "\\System32\\WindowsPowerShell\\v1.0\\powershell.exe"
    readonly property string script: decodeURIComponent(String(Qt.resolvedUrl("displays.ps1"))
        .replace(/^file:\/\/\//, "")).replace(/\//g, "\\")

    function start(args: var) {
        switching = args[0] === "set" ? args[1] : ""
        runner.command = [powershell, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", script]
            .concat(args)
        runner.run()
    }

    // Reads the state again, once the helper is free
    function refresh() {
        if (runner.running) {
            if (queued === "")
                queued = "list"
            return
        }
        start(["list"])
    }

    // Switches to a layout: extend, clone, only:ID, only:main or custom:ID,ID,...
    function apply(layout: string) {
        if (layout === "")
            return
        if (runner.running) {
            queued = layout
            return
        }
        start(["set", layout])
    }

    function next() {
        const job = queued
        queued = ""
        if (job === "list")
            start(["list"])
        else if (job !== "")
            start(["set", job])
    }

    property Process helper: Process {
        id: runner

        shell: false
        timeout: 15000
        encoding: "utf-8"
        onFinished: {
            const parsed = Logic.parseState(runner.output)
            if (parsed.ok) {
                displays.state = parsed.state
                displays.error = ""
            } else {
                displays.error = qsTr("Couldn't read the displays")
                console.warn("Displays: " + parsed.error)
            }
            displays.next()
        }
        onFailed: reason => {
            const message = Logic.errorText(runner.errorOutput, reason)
            console.warn("Displays: " + message)
            if (displays.switching !== "") {
                displays.error = Logic.switchError(displays.state, displays.switching)
                // Read again, so the popup shows what's really on
                if (displays.queued === "")
                    displays.queued = "list"
            } else {
                displays.error = qsTr("Couldn't read the displays")
            }
            displays.next()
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
