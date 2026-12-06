<#
.SYNOPSIS
    Reads and switches the display layout for the Displays widget.

.DESCRIPTION
    list           Prints the layout and every connected monitor as one line of JSON; an active monitor also has its mode, rotation, HDR state, the modes it offers and its native resolution.
    check LAYOUT   Asks Windows whether LAYOUT would work, without switching, then prints the state as list does.
    set LAYOUT     Switches to LAYOUT, then prints the new state as list does.
    mode ID WxH@RATE [LABEL]   Sets a monitor's resolution and refresh rate, and starts a 15-second timer that puts the old ones back unless keep ends it. LABEL is the text list reports for the change.
    rotate ID DEGREES [LABEL]  Turns a monitor to 0, 90, 180 or 270 degrees, with the same timer.
    keep ID                Saves the pending change: the monitor's current resolution, refresh rate and orientation, exactly as they are.
    revert ID              Puts back what the monitor had before the pending change.
    watch TOKEN            The timer mode and rotate start; not for direct use.
    restore                Returns every display to the configuration Windows has saved; takes no monitor id.
    hdr ID on|off          Turns HDR on or off on a monitor that supports it.
    main ID                Makes the monitor the main display. If a step fails, every display's position is put back.
    check COMMAND ...      Asks Windows whether a layout or one of the changes above would work, without changing anything;
                           check main asks SetDisplayConfig whether the whole moved layout would work.

    -PendingFile PATH      The pending change's file, by default in %LOCALAPPDATA%\YASB; the tests pass one of their own.
                           list reports the pending change as pending: null or { id, label, deadline }, the deadline in Unix milliseconds.

    LAYOUT is extend, clone, only:ID, only:main or custom:ID,ID,... (those monitors, extended). On failure the
    script writes {"error": "..."} to the error output and exits with 1. Needs no admin rights. Runs in Windows
    PowerShell 5.1 and PowerShell 7.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory, Position = 0)]
    [ValidateSet('list', 'check', 'set', 'mode', 'rotate', 'keep', 'revert', 'hdr', 'main', 'restore', 'watch')]
    [string] $Command,
    # The pending change's file; tests pass one of their own
    [string] $PendingFile = '',
    [Parameter(Position = 1, ValueFromRemainingArguments)][string[]] $Rest = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
# The commands that change one monitor's settings; check followed by one of them only asks Windows
$changes = 'mode', 'rotate', 'keep', 'revert', 'restore', 'hdr', 'main'
$pendingPath = if ($PendingFile -ne '') { $PendingFile } else { Join-Path $env:LOCALAPPDATA 'YASB\avodahrwx.displays.pending.json' }
# Milliseconds a change waits for Keep, and how long past its deadline a file is still taken as pending
$keepMilliseconds = 15000
$staleMilliseconds = 30000

function Get-Now { [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() }

# The pending change ({ token, id, label, deadline, revert }), or $null when there is none or the file is unreadable
function Read-Pending {
    if (-not (Test-Path -LiteralPath $pendingPath)) { return $null }
    try { $pending = [IO.File]::ReadAllText($pendingPath) | ConvertFrom-Json } catch { return $null }
    if ($null -eq $pending -or @($pending.PSObject.Properties.Name) -notcontains 'token') { return $null }
    $pending
}

function Write-Pending($Pending) {
    $folder = Split-Path -Parent $pendingPath
    if (-not (Test-Path -LiteralPath $folder)) { New-Item -ItemType Directory -Path $folder -Force | Out-Null }
    [IO.File]::WriteAllText($pendingPath, ($Pending | ConvertTo-Json -Compress -Depth 4), [Text.UTF8Encoding]::new($false))
}

# Deletes the pending file when it still holds this token
function Remove-Pending([string] $Token) {
    $pending = Read-Pending
    if ($null -ne $pending -and $pending.token -eq $Token) { Remove-Item -LiteralPath $pendingPath -Force -ErrorAction SilentlyContinue }
}

# Starts the safety timer as its own hidden process, which outlives this helper and YASB
function Start-Watch([string] $Token) {
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $arguments = @('-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
        '-File', ('"' + $PSCommandPath + '"'), 'watch', $Token)
    if ($PendingFile -ne '') { $arguments += @('-PendingFile', ('"' + $PendingFile + '"')) }
    Start-Process -FilePath $powershell -ArgumentList $arguments -WindowStyle Hidden | Out-Null
}

# Records a change before it's applied, and starts its timer: YASB may stop this helper as soon as the screens change
function Start-Pending($Monitor, [string] $Label, [string[]] $Revert) {
    $token = [Guid]::NewGuid().ToString('N')
    Write-Pending ([ordered]@{ token = $token; id = $Monitor.Id; label = $Label; deadline = (Get-Now) + $keepMilliseconds
        revert = $Revert })
    Start-Watch $token
    $token
}

# Refuses a new change while one waits for Keep
function Assert-NothingPending {
    $pending = Read-Pending
    if ($null -ne $pending -and [long]$pending.deadline + $staleMilliseconds -gt (Get-Now)) {
        throw 'A change is already waiting for Keep'
    }
}

# The pending change for this monitor, or an error
function Get-PendingFor($Monitor) {
    $pending = Read-Pending
    if ($null -eq $pending -or $pending.id -ne $Monitor.Id) { throw "No change is waiting for Keep on $($Monitor.Name)" }
    $pending
}

# Applies a pending change's revert (a mode or rotate, unsaved); a check revert only asks Windows, for the tests
function Invoke-Revert($Pending) {
    $revert = @($Pending.revert)
    if ($revert[0] -eq 'check') {
        Invoke-Change $revert[1] @($revert | Select-Object -Skip 2) $true $false
    }
    else {
        Invoke-Change $revert[0] @($revert | Select-Object -Skip 1) $false $false
    }
}

# The safety timer: waits for the deadline, then puts the change back unless Keep or Revert ended it
function Invoke-Watch([string] $Token) {
    while ($true) {
        $pending = Read-Pending
        if ($null -eq $pending -or $pending.token -ne $Token) { return }
        $left = [long]$pending.deadline - (Get-Now)
        if ($left -le 0) { break }
        Start-Sleep -Milliseconds ([int][math]::Min($left, 1000))
    }
    Remove-Pending $Token
    Invoke-Revert $pending
}

$displayConfig = @'
using System;
using System.Runtime.InteropServices;

public static class DisplayConfig
{
    public const uint QDC_ALL_PATHS = 0x1;
    public const uint QDC_ONLY_ACTIVE_PATHS = 0x2;
    public const uint SDC_TOPOLOGY_CLONE = 0x2;
    public const uint SDC_TOPOLOGY_EXTEND = 0x4;
    public const uint SDC_TOPOLOGY_SUPPLIED = 0x10;
    public const uint SDC_USE_SUPPLIED_DISPLAY_CONFIG = 0x20;
    public const uint SDC_USE_DATABASE_CURRENT = 0xF;
    public const uint SDC_VALIDATE = 0x40;
    public const uint SDC_APPLY = 0x80;
    public const uint SDC_SAVE_TO_DATABASE = 0x200;
    public const uint SDC_ALLOW_CHANGES = 0x400;
    public const uint SDC_ALLOW_PATH_ORDER_CHANGES = 0x2000;
    public const uint PATH_ACTIVE = 0x1;
    public const uint MODE_SOURCE = 1;
    public const int ENUM_CURRENT_SETTINGS = -1;
    public const int ENUM_REGISTRY_SETTINGS = -2;
    public const uint DM_INTERLACED = 0x2;
    public const uint DM_POSITION = 0x20;
    public const uint DM_DISPLAYORIENTATION = 0x80;
    public const uint DM_PELSWIDTH = 0x80000;
    public const uint DM_PELSHEIGHT = 0x100000;
    public const uint DM_DISPLAYFREQUENCY = 0x400000;
    public const uint CDS_UPDATEREGISTRY = 0x1;
    public const uint CDS_TEST = 0x2;
    public const uint CDS_SET_PRIMARY = 0x10;
    public const uint CDS_NORESET = 0x10000000;
    const uint MODE_IDX_INVALID = 0xFFFFFFFF;
    const int ERROR_INSUFFICIENT_BUFFER = 122;

    [StructLayout(LayoutKind.Sequential)]
    public struct LUID { public uint Low; public int High; }

    [StructLayout(LayoutKind.Sequential)]
    public struct SourceInfo { public LUID adapterId; public uint id; public uint modeInfoIdx; public uint statusFlags; }

    [StructLayout(LayoutKind.Sequential)]
    public struct Rational { public uint numerator; public uint denominator; }

    [StructLayout(LayoutKind.Sequential)]
    public struct TargetInfo
    {
        public LUID adapterId; public uint id; public uint modeInfoIdx; public uint outputTechnology;
        public uint rotation; public uint scaling; public Rational refreshRate; public uint scanLineOrdering;
        public int targetAvailable; public uint statusFlags;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct PathInfo { public SourceInfo sourceInfo; public TargetInfo targetInfo; public uint flags; }

    // Only the fields this script reads; a source mode keeps its desktop position at offsets 28 and 32
    [StructLayout(LayoutKind.Explicit, Size = 64)]
    public struct ModeInfo
    {
        [FieldOffset(0)] public uint infoType;
        [FieldOffset(4)] public uint id;
        [FieldOffset(8)] public LUID adapterId;
        [FieldOffset(28)] public int positionX;
        [FieldOffset(32)] public int positionY;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct DeviceInfoHeader { public uint type; public uint size; public LUID adapterId; public uint id; }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct TargetName
    {
        public DeviceInfoHeader header; public uint flags; public uint outputTechnology;
        public ushort edidManufactureId; public ushort edidProductCodeId; public uint connectorInstance;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string monitorFriendlyDeviceName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string monitorDevicePath;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct SourceName
    {
        public DeviceInfoHeader header;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string viewGdiDeviceName;
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct Rect { public int left; public int top; public int right; public int bottom; }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct MonitorInfoEx
    {
        public uint size; public Rect monitor; public Rect work; public uint flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string device;
    }

    // DEVMODEW as a display uses it (220 bytes)
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    public struct DevMode
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string deviceName;
        public ushort specVersion; public ushort driverVersion; public ushort size; public ushort driverExtra;
        public uint fields;
        public int positionX; public int positionY; public uint displayOrientation; public uint displayFixedOutput;
        public short color; public short duplex; public short yResolution; public short ttOption; public short collate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string formName;
        public ushort logPixels; public uint bitsPerPel; public uint pelsWidth; public uint pelsHeight;
        public uint displayFlags; public uint displayFrequency;
        public uint icmMethod; public uint icmIntent; public uint mediaType; public uint ditherType;
        public uint reserved1; public uint reserved2; public uint panningWidth; public uint panningHeight;
    }

    // DISPLAYCONFIG_TARGET_PREFERRED_MODE: the header, then the preferred width and height (80 bytes in all)
    [StructLayout(LayoutKind.Explicit, Size = 80)]
    public struct PreferredMode
    {
        [FieldOffset(0)] public DeviceInfoHeader header;
        [FieldOffset(20)] public uint width;
        [FieldOffset(24)] public uint height;
    }

    // DISPLAYCONFIG_GET_ADVANCED_COLOR_INFO_2 (36 bytes); the older DISPLAYCONFIG_GET_ADVANCED_COLOR_INFO is its first
    // 32 bytes
    [StructLayout(LayoutKind.Sequential)]
    public struct ColorInfo
    {
        public DeviceInfoHeader header; public uint value; public uint colorEncoding; public uint bitsPerColorChannel;
        public uint activeColorMode;
    }

    public class Hdr { public bool Supported; public bool On; }

    // DISPLAYCONFIG_SET_HDR_STATE and DISPLAYCONFIG_SET_ADVANCED_COLOR_STATE: the header, then bit 0 on or off
    [StructLayout(LayoutKind.Sequential)]
    public struct ColorState { public DeviceInfoHeader header; public uint value; }

    delegate bool MonitorEnumProc(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data);

    public class Config { public PathInfo[] Paths; public ModeInfo[] Modes; }

    [DllImport("user32.dll")]
    static extern int GetDisplayConfigBufferSizes(uint flags, out uint numPaths, out uint numModes);

    [DllImport("user32.dll")]
    static extern int QueryDisplayConfig(uint flags, ref uint numPaths, [Out] PathInfo[] paths, ref uint numModes,
        [Out] ModeInfo[] modes, IntPtr topology);

    [DllImport("user32.dll")]
    static extern int DisplayConfigGetDeviceInfo(ref TargetName request);

    [DllImport("user32.dll", EntryPoint = "DisplayConfigGetDeviceInfo")]
    static extern int DisplayConfigGetSourceName(ref SourceName request);

    [DllImport("user32.dll")]
    static extern bool EnumDisplayMonitors(IntPtr dc, IntPtr clip, MonitorEnumProc callback, IntPtr data);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool GetMonitorInfoW(IntPtr monitor, ref MonitorInfoEx info);

    [DllImport("user32.dll")]
    static extern int SetDisplayConfig(uint numPaths, [In] PathInfo[] paths, uint numModes, [In] ModeInfo[] modes,
        uint flags);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool EnumDisplaySettingsW(string deviceName, int modeNum, ref DevMode mode);

    [DllImport("user32.dll", EntryPoint = "DisplayConfigGetDeviceInfo")]
    static extern int DisplayConfigGetPreferredMode(ref PreferredMode request);

    [DllImport("user32.dll", EntryPoint = "DisplayConfigGetDeviceInfo")]
    static extern int DisplayConfigGetColorInfo(ref ColorInfo request);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern int ChangeDisplaySettingsExW(string deviceName, ref DevMode mode, IntPtr window, uint flags, IntPtr param);

    [DllImport("user32.dll", EntryPoint = "ChangeDisplaySettingsExW")]
    static extern int ChangeDisplaySettingsNull(IntPtr deviceName, IntPtr mode, IntPtr window, uint flags, IntPtr param);

    [DllImport("user32.dll")]
    static extern int DisplayConfigSetDeviceInfo(ref ColorState request);

    public static Config Query(uint flags)
    {
        for (int attempt = 0; attempt < 5; attempt++)
        {
            uint numPaths, numModes;
            int result = GetDisplayConfigBufferSizes(flags, out numPaths, out numModes);
            if (result != 0)
                throw new InvalidOperationException("GetDisplayConfigBufferSizes failed with code " + result);
            PathInfo[] paths = new PathInfo[numPaths];
            ModeInfo[] modes = new ModeInfo[numModes];
            result = QueryDisplayConfig(flags, ref numPaths, paths, ref numModes, modes, IntPtr.Zero);
            if (result == ERROR_INSUFFICIENT_BUFFER)
                continue;
            if (result != 0)
                throw new InvalidOperationException("QueryDisplayConfig failed with code " + result);
            Array.Resize(ref paths, (int)numPaths);
            Array.Resize(ref modes, (int)numModes);
            Config config = new Config();
            config.Paths = paths;
            config.Modes = modes;
            return config;
        }
        throw new InvalidOperationException("The display configuration kept changing while it was read");
    }

    public static TargetName GetTargetName(LUID adapterId, uint targetId)
    {
        TargetName request = new TargetName();
        request.header.type = 2; // DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME
        request.header.size = (uint)Marshal.SizeOf(typeof(TargetName));
        request.header.adapterId = adapterId;
        request.header.id = targetId;
        int result = DisplayConfigGetDeviceInfo(ref request);
        if (result != 0)
            throw new InvalidOperationException("DisplayConfigGetDeviceInfo failed with code " + result);
        return request;
    }

    // The GDI name of a source, such as \\.\DISPLAY1, or "" when Windows has none for it
    public static string GetGdiName(LUID adapterId, uint sourceId)
    {
        SourceName request = new SourceName();
        request.header.type = 1; // DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME
        request.header.size = (uint)Marshal.SizeOf(typeof(SourceName));
        request.header.adapterId = adapterId;
        request.header.id = sourceId;
        return DisplayConfigGetSourceName(ref request) == 0 ? request.viewGdiDeviceName : "";
    }

    // The HMONITOR (as a number) of the display a source shows, or 0 when Windows has none for it
    public static long GetMonitorHandle(LUID adapterId, uint sourceId)
    {
        string wanted = GetGdiName(adapterId, sourceId);
        if (wanted == "")
            return 0;
        long found = 0;
        MonitorEnumProc callback = delegate(IntPtr monitor, IntPtr dc, IntPtr rect, IntPtr data)
        {
            MonitorInfoEx info = new MonitorInfoEx();
            info.size = (uint)Marshal.SizeOf(typeof(MonitorInfoEx));
            if (GetMonitorInfoW(monitor, ref info) && info.device == wanted)
            {
                found = monitor.ToInt64();
                return false;
            }
            return true;
        };
        EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, callback, IntPtr.Zero);
        GC.KeepAlive(callback);
        return found;
    }

    public static DevMode NewDevMode()
    {
        DevMode mode = new DevMode();
        mode.size = (ushort)Marshal.SizeOf(typeof(DevMode));
        return mode;
    }

    // ENUM_CURRENT_SETTINGS or ENUM_REGISTRY_SETTINGS (the saved ones) of a source, by its GDI name
    public static DevMode GetSettings(string device, int which)
    {
        DevMode mode = NewDevMode();
        if (!EnumDisplaySettingsW(device, which, ref mode))
            throw new InvalidOperationException("Windows has no " + (which == ENUM_REGISTRY_SETTINGS ? "saved" : "current")
                + " settings for " + device);
        return mode;
    }

    // Every mode Windows offers the source
    public static DevMode[] ListModes(string device)
    {
        System.Collections.Generic.List<DevMode> modes = new System.Collections.Generic.List<DevMode>();
        for (int index = 0; ; index++)
        {
            DevMode mode = NewDevMode();
            if (!EnumDisplaySettingsW(device, index, ref mode))
                break;
            modes.Add(mode);
        }
        return modes.ToArray();
    }

    // A mode's width and height as the monitor stands unrotated: a portrait orientation (1 or 3) swaps them
    public static uint[] Upright(DevMode mode)
    {
        bool tall = mode.displayOrientation == 1 || mode.displayOrientation == 3;
        return tall ? new uint[] { mode.pelsHeight, mode.pelsWidth } : new uint[] { mode.pelsWidth, mode.pelsHeight };
    }

    // The monitor's own preferred resolution, or null when Windows doesn't say
    public static uint[] GetPreferredSize(LUID adapterId, uint targetId)
    {
        PreferredMode request = new PreferredMode();
        request.header.type = 3; // DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_PREFERRED_MODE
        request.header.size = (uint)Marshal.SizeOf(typeof(PreferredMode));
        request.header.adapterId = adapterId;
        request.header.id = targetId;
        if (DisplayConfigGetPreferredMode(ref request) != 0 || request.width == 0 || request.height == 0)
            return null;
        return new uint[] { request.width, request.height };
    }

    // Whether the monitor supports HDR and has it on. Windows 11 24H2 and later answer type 15
    // (GET_ADVANCED_COLOR_INFO_2: bit 4 highDynamicRangeSupported, bit 5 highDynamicRangeUserEnabled); older ones
    // type 9 (GET_ADVANCED_COLOR_INFO: bit 0 advancedColorSupported, bit 1 advancedColorEnabled)
    public static Hdr GetHdr(LUID adapterId, uint targetId)
    {
        Hdr hdr = new Hdr();
        ColorInfo request = new ColorInfo();
        request.header.type = 15;
        request.header.size = (uint)Marshal.SizeOf(typeof(ColorInfo));
        request.header.adapterId = adapterId;
        request.header.id = targetId;
        if (DisplayConfigGetColorInfo(ref request) == 0)
        {
            hdr.Supported = (request.value & 0x10) != 0;
            hdr.On = (request.value & 0x20) != 0;
            return hdr;
        }
        request = new ColorInfo();
        request.header.type = 9;
        request.header.size = 32;
        request.header.adapterId = adapterId;
        request.header.id = targetId;
        if (DisplayConfigGetColorInfo(ref request) == 0)
        {
            hdr.Supported = (request.value & 0x1) != 0;
            hdr.On = (request.value & 0x2) != 0;
        }
        return hdr;
    }

    // Sets a source's mode: flags 0 changes it until it's saved or put back, CDS_TEST only asks Windows,
    // CDS_UPDATEREGISTRY changes and saves it. 0 means it worked; otherwise a DISP_CHANGE code
    public static int ChangeSettings(string device, DevMode mode, uint flags)
    {
        return ChangeDisplaySettingsExW(device, ref mode, IntPtr.Zero, flags, IntPtr.Zero);
    }

    // Applies every change made with CDS_NORESET at once
    public static int ApplyPending()
    {
        return ChangeDisplaySettingsNull(IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, 0, IntPtr.Zero);
    }

    // The mode with a new resolution and rate, given as the unrotated monitor's; a monitor in portrait takes them swapped
    public static DevMode Sized(DevMode mode, uint width, uint height, uint rate)
    {
        if (mode.displayOrientation == 1 || mode.displayOrientation == 3)
        {
            uint swap = width;
            width = height;
            height = swap;
        }
        mode.pelsWidth = width;
        mode.pelsHeight = height;
        mode.displayFrequency = rate;
        mode.fields = DM_PELSWIDTH | DM_PELSHEIGHT | DM_DISPLAYFREQUENCY;
        return mode;
    }

    // The mode turned to an orientation (0 to 3, DMDO_DEFAULT to DMDO_270), its sides swapped when that changes
    // between landscape and portrait
    public static DevMode Rotated(DevMode mode, uint orientation)
    {
        bool wasTall = mode.displayOrientation == 1 || mode.displayOrientation == 3;
        bool isTall = orientation == 1 || orientation == 3;
        if (wasTall != isTall)
        {
            uint swap = mode.pelsWidth;
            mode.pelsWidth = mode.pelsHeight;
            mode.pelsHeight = swap;
        }
        mode.displayOrientation = orientation;
        mode.fields = DM_DISPLAYORIENTATION | DM_PELSWIDTH | DM_PELSHEIGHT;
        return mode;
    }

    public static DevMode Moved(DevMode mode, int x, int y)
    {
        mode.positionX = x;
        mode.positionY = y;
        mode.fields = DM_POSITION;
        return mode;
    }

    // The mode with the fields that keep or put back a resolution, rate and orientation
    public static DevMode Whole(DevMode mode)
    {
        mode.fields = DM_PELSWIDTH | DM_PELSHEIGHT | DM_DISPLAYFREQUENCY | DM_DISPLAYORIENTATION;
        return mode;
    }

    // Turns HDR on or off: type 16 (SET_HDR_STATE, Windows 11 24H2 and later), then type 10
    // (SET_ADVANCED_COLOR_STATE). 0 means it worked; otherwise the second call's code
    public static int SetHdr(LUID adapterId, uint targetId, bool on)
    {
        ColorState request = new ColorState();
        request.header.type = 16;
        request.header.size = (uint)Marshal.SizeOf(typeof(ColorState));
        request.header.adapterId = adapterId;
        request.header.id = targetId;
        request.value = on ? 1u : 0u;
        if (DisplayConfigSetDeviceInfo(ref request) == 0)
            return 0;
        request.header.type = 10;
        return DisplayConfigSetDeviceInfo(ref request);
    }

    // The path turned on, with no modes, so Windows picks each monitor's mode and position
    public static PathInfo Activated(PathInfo path)
    {
        path.flags = PATH_ACTIVE;
        path.sourceInfo.modeInfoIdx = MODE_IDX_INVALID;
        path.targetInfo.modeInfoIdx = MODE_IDX_INVALID;
        return path;
    }

    public static int Set(PathInfo[] paths, uint flags)
    {
        uint count = paths == null ? 0u : (uint)paths.Length;
        return SetDisplayConfig(count, paths, 0, null, flags);
    }

    // Returns to the configuration Windows has saved (or, with validate, only checks that it could). 0 means it
    // worked; otherwise an ERROR_ code
    public static int Restore(bool validate)
    {
        uint flags = SDC_USE_DATABASE_CURRENT | (validate ? SDC_VALIDATE : SDC_APPLY);
        return SetDisplayConfig(0, null, 0, null, flags);
    }

    // Asks Windows whether the configuration would work with every source mode moved by (-dx, -dy), the way the
    // main display moves everything; nothing is applied. 0 means it would; otherwise an ERROR_ code
    public static int ValidateMoved(Config config, int dx, int dy)
    {
        ModeInfo[] modes = (ModeInfo[])config.Modes.Clone();
        for (int i = 0; i < modes.Length; i++)
        {
            if (modes[i].infoType != MODE_SOURCE)
                continue;
            modes[i].positionX -= dx;
            modes[i].positionY -= dy;
        }
        uint flags = SDC_VALIDATE | SDC_USE_SUPPLIED_DISPLAY_CONFIG | SDC_ALLOW_CHANGES;
        return SetDisplayConfig((uint)config.Paths.Length, config.Paths, (uint)modes.Length, modes, flags);
    }
}
'@

# DISPLAYCONFIG_VIDEO_OUTPUT_TECHNOLOGY values, as the names the popup shows
$connections = @{ 0 = 'VGA'; 4 = 'DVI'; 5 = 'HDMI'; 6 = 'Internal'; 10 = 'DisplayPort'; 11 = 'Internal'; 13 = 'Internal'
    15 = 'Wireless'; 18 = 'USB-C' }

function Get-Connection([uint32] $Technology) {
    if ($Technology -eq [uint32]2147483648) { return 'Internal' }
    if ($Technology -le 100 -and $connections.ContainsKey([int]$Technology)) { return $connections[[int]$Technology] }
    ''
}

# An adapter and an id, from a path's sourceInfo or targetInfo
function Get-Key($Info) {
    '{0}:{1}:{2}' -f $Info.adapterId.Low, $Info.adapterId.High, $Info.id
}

# \\?\DISPLAY#DEL4321#5&2a1b3c&0&UID4354#{guid} as DISPLAY\DEL4321\5&2A1B3C&0&UID4354, the form WMI names it by
function Get-DeviceKey([string] $DevicePath) {
    $parts = @(($DevicePath -replace '^\\\\\?\\', '') -split '#')
    if ($parts.Count -lt 3) { return '' }
    ($parts[0..2] -join '\').ToUpperInvariant()
}

# Each monitor's EDID serial number, by its device key
function Read-Serials {
    $serials = @{}
    foreach ($monitor in @(Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorID -ErrorAction SilentlyContinue)) {
        $serial = -join @($monitor.SerialNumberID | Where-Object { $_ -ne 0 } | ForEach-Object { [char]$_ })
        $serials[($monitor.InstanceName -replace '_\d+$', '').ToUpperInvariant()] = $serial.Trim()
    }
    $serials
}

# The EDID's maker and product code with its serial, which stays the same on any port; the device path without a
# serial, which changes with the port
function Get-MonitorId([string] $DeviceKey, [hashtable] $Serials, [string] $TargetKey) {
    if ($DeviceKey -eq '') { return 'target-' + ($TargetKey -replace ':', '-') }
    $parts = $DeviceKey -split '\\'
    $serial = if ($Serials.ContainsKey($DeviceKey)) { $Serials[$DeviceKey] } else { '' }
    $id = if ($serial -ne '' -and $serial -ne '0') { "$($parts[1])-$serial" } else { $parts[1..2] -join '-' }
    $id -replace '[^A-Za-z0-9._&-]', '_'
}

# Every connected monitor, in Windows' order, with whether it's on and whether it's the main display
function Read-Monitors {
    $all = [DisplayConfig]::Query([DisplayConfig]::QDC_ALL_PATHS)
    $active = [DisplayConfig]::Query([DisplayConfig]::QDC_ONLY_ACTIVE_PATHS)
    $serials = Read-Serials
    $seen = @{}
    $monitors = foreach ($path in $all.Paths) {
        $target = $path.targetInfo
        if ($target.targetAvailable -eq 0) { continue }
        $key = Get-Key $target
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $name = [DisplayConfig]::GetTargetName($target.adapterId, $target.id)
        $activePath = @($active.Paths | Where-Object { (Get-Key $_.targetInfo) -eq $key }) | Select-Object -First 1
        $isMain = $false
        $handle = [int64]0
        $gdi = ''
        $hz = 0
        if ($null -ne $activePath) {
            $handle = [DisplayConfig]::GetMonitorHandle($activePath.sourceInfo.adapterId, $activePath.sourceInfo.id)
            $gdi = [DisplayConfig]::GetGdiName($activePath.sourceInfo.adapterId, $activePath.sourceInfo.id)
            $refresh = $activePath.targetInfo.refreshRate
            if ($refresh.denominator -ne 0) { $hz = [math]::Round($refresh.numerator / $refresh.denominator, 2) }
            $index = $activePath.sourceInfo.modeInfoIdx
            if ($index -lt $active.Modes.Count) {
                $mode = $active.Modes[$index]
                $isMain = $mode.infoType -eq [DisplayConfig]::MODE_SOURCE -and $mode.positionX -eq 0 -and $mode.positionY -eq 0
            }
        }
        [pscustomobject]@{
            Id         = Get-MonitorId (Get-DeviceKey $name.monitorDevicePath) $serials $key
            Name       = "$($name.monitorFriendlyDeviceName)".Trim()
            Connection = Get-Connection $target.outputTechnology
            Active     = $null -ne $activePath
            Main       = $isMain
            Handle     = $handle
            Gdi        = $gdi
            Hz         = $hz
            Target     = $target
            TargetKey = $key
            AdapterHigh = $target.adapterId.High
            AdapterLow = $target.adapterId.Low
            TargetId   = $target.id
        }
    }
    # A fixed order, whatever the paths' order says, so the tiles and cards don't move after a switch
    $sorted = @($monitors | Sort-Object -Property AdapterHigh, AdapterLow, TargetId)
    # Two monitors with the same EDID serial get the same id; every one after the first adds its target id
    $usedIds = @{}
    foreach ($monitor in $sorted) {
        if ($usedIds.ContainsKey($monitor.Id)) { $monitor.Id = "$($monitor.Id)-$($monitor.TargetId)" }
        $usedIds[$monitor.Id] = $true
    }
    $sorted
}

# extend: every active path has its own source; clone: they share one; single: one path is active
function Read-Layout {
    $paths = @([DisplayConfig]::Query([DisplayConfig]::QDC_ONLY_ACTIVE_PATHS).Paths)
    if ($paths.Count -eq 0) { return 'other' }
    if ($paths.Count -eq 1) { return 'single' }
    $sources = @($paths | ForEach-Object { Get-Key $_.sourceInfo } | Sort-Object -Unique)
    if ($sources.Count -eq $paths.Count) { return 'extend' }
    if ($sources.Count -eq 1) { return 'clone' }
    'other'
}

# An active monitor's mode, rotation, HDR, the modes it offers (each resolution once, largest first, with its whole-
# number refresh rates, highest first) and its native resolution. Widths and heights are the unrotated monitor's
function Read-Display($Monitor) {
    $current = [DisplayConfig]::GetSettings($Monitor.Gdi, [DisplayConfig]::ENUM_CURRENT_SETTINGS)
    $size = [DisplayConfig]::Upright($current)
    $table = @{}
    foreach ($mode in [DisplayConfig]::ListModes($Monitor.Gdi)) {
        if (($mode.displayFlags -band [DisplayConfig]::DM_INTERLACED) -ne 0 -or $mode.displayFrequency -le 1) { continue }
        $sides = [DisplayConfig]::Upright($mode)
        $key = '{0}x{1}' -f $sides[0], $sides[1]
        if (-not $table.ContainsKey($key)) {
            $table[$key] = @{ Width = [int]$sides[0]; Height = [int]$sides[1]; Rates = @{} }
        }
        $table[$key].Rates[[int]$mode.displayFrequency] = $true
    }
    $modes = @($table.Values |
        Sort-Object -Property @{ Expression = { $_.Width * $_.Height }; Descending = $true },
            @{ Expression = { $_.Width }; Descending = $true } |
        ForEach-Object {
            [ordered]@{ width = $_.Width; height = $_.Height; rates = @($_.Rates.Keys | Sort-Object -Descending) }
        })
    $preferred = [DisplayConfig]::GetPreferredSize($Monitor.Target.adapterId, $Monitor.Target.id)
    $native = if ($null -ne $preferred) { [ordered]@{ width = [int]$preferred[0]; height = [int]$preferred[1] } }
        elseif ($modes.Count -gt 0) { [ordered]@{ width = $modes[0].width; height = $modes[0].height } }
        else { $null }
    $hdr = [DisplayConfig]::GetHdr($Monitor.Target.adapterId, $Monitor.Target.id)
    $rate = [int]$current.displayFrequency
    [ordered]@{
        mode     = [ordered]@{ width = [int]$size[0]; height = [int]$size[1]; hz = $(if ($Monitor.Hz -gt 0) { $Monitor.Hz } else { $rate }); rate = $rate }
        rotation = [int]$current.displayOrientation * 90
        hdr      = [ordered]@{ supported = $hdr.Supported; on = $hdr.On }
        modes    = $modes
        native   = $native
    }
}

function Get-State {
    $monitors = Read-Monitors
    [ordered]@{
        layout   = Read-Layout
        monitors = @($monitors | ForEach-Object {
                $entry = [ordered]@{ id = $_.Id; name = $_.Name; connection = $_.Connection; active = $_.Active; main = $_.Main
                    hmonitor = $_.Handle }
                if ($_.Active -and $_.Gdi -ne '') {
                    # One monitor Windows can't read right now (a mode change in progress) loses its display fields
                    # instead of turning the whole state into an error
                    $monitor = $_
                    try {
                        $display = Read-Display $monitor
                        foreach ($key in $display.Keys) { $entry[$key] = $display[$key] }
                    }
                    catch {
                        [Console]::Error.WriteLine("Displays: couldn't read the settings of $($monitor.Name): $($_.Exception.Message)")
                    }
                }
                $entry
            })
        pending  = $(
            $found = Read-Pending
            if ($null -eq $found) { $null }
            elseif ([long]$found.deadline + $staleMilliseconds -lt (Get-Now)) {
                # Its timer never ran (a sign-out, say); Windows has its saved settings back by now
                Remove-Item -LiteralPath $pendingPath -Force -ErrorAction SilentlyContinue
                $null
            }
            else { [ordered]@{ id = $found.id; label = $found.label; deadline = [long]$found.deadline } })
    }
}

# The ids of the monitors a layout turns on
function Resolve-Layout([string] $Value, $Monitors) {
    if ($Value -eq 'only:main') {
        $main = @(@($Monitors | Where-Object { $_.Main }) + @($Monitors | Where-Object { $_.Active })) | Select-Object -First 1
        if ($null -eq $main) { throw 'No monitor is on' }
        return , @($main.Id)
    }
    if ($Value -match '^only:(.+)$') { return , @($Matches[1]) }
    if ($Value -match '^custom:(.+)$') { return , @($Matches[1] -split ',' | Where-Object { $_ -ne '' }) }
    throw "Unknown layout: $Value"
}

# Switches to the layout, or with Validate asks Windows whether it would work
function Invoke-Layout([string] $Value, [bool] $Validate) {
    $action = if ($Validate) { [DisplayConfig]::SDC_VALIDATE } else { [DisplayConfig]::SDC_APPLY }
    if ($Value -eq 'extend' -or $Value -eq 'clone') {
        # Windows' stored layout for these monitors, as Win+P uses
        $topology = if ($Value -eq 'extend') { [DisplayConfig]::SDC_TOPOLOGY_EXTEND } else { [DisplayConfig]::SDC_TOPOLOGY_CLONE }
        $result = [DisplayConfig]::Set($null, $action -bor $topology)
        if ($result -ne 0) { throw "Windows refused $Value (code $result)" }
        return
    }
    $monitors = Read-Monitors
    $ids = Resolve-Layout $Value $monitors
    $ids = @($ids | Select-Object -Unique)
    if ($ids.Count -eq 0) { throw "$Value names no monitor" }
    if ($Value -like 'custom:*') {
        # The main display first, then the monitors on now, then the rest, so they keep their sources where possible
        $ids = @(
            @($ids | Where-Object { $id = $_; @($monitors | Where-Object { $_.Id -eq $id -and $_.Main }).Count -gt 0 }) +
            @($ids | Where-Object { $id = $_; @($monitors | Where-Object { $_.Id -eq $id -and $_.Active -and -not $_.Main }).Count -gt 0 }) +
            @($ids | Where-Object { $id = $_; @($monitors | Where-Object { $_.Id -eq $id -and $_.Active }).Count -eq 0 }))
    }
    $all = [DisplayConfig]::Query([DisplayConfig]::QDC_ALL_PATHS)
    $usedSources = @{}
    $chosen = foreach ($id in $ids) {
        $monitor = @($monitors | Where-Object { $_.Id -eq $id }) | Select-Object -First 1
        if ($null -eq $monitor) { throw "No connected monitor has the id $id" }
        $candidates = @($all.Paths | Where-Object {
                $_.targetInfo.targetAvailable -ne 0 -and (Get-Key $_.targetInfo) -eq $monitor.TargetKey })
        # The path the monitor uses now comes first, so it keeps its display source
        $ordered = @($candidates | Where-Object { ($_.flags -band [DisplayConfig]::PATH_ACTIVE) -ne 0 }) +
            @($candidates | Where-Object { ($_.flags -band [DisplayConfig]::PATH_ACTIVE) -eq 0 })
        $pick = $null
        foreach ($path in $ordered) {
            $source = Get-Key $path.sourceInfo
            if (-not $usedSources.ContainsKey($source)) {
                $usedSources[$source] = $true
                $pick = $path
                break
            }
        }
        if ($null -eq $pick) { throw "No free display source for $($monitor.Name)" }
        [DisplayConfig]::Activated($pick)
    }
    $paths = [DisplayConfig+PathInfo[]]@($chosen)
    # First Windows' saved modes for these paths (it fails when it has none); then modes it picks, which it saves
    $saved = $action -bor [DisplayConfig]::SDC_TOPOLOGY_SUPPLIED -bor [DisplayConfig]::SDC_ALLOW_PATH_ORDER_CHANGES
    $first = [DisplayConfig]::Set($paths, $saved)
    if ($first -eq 0) { return }
    $picked = $action -bor [DisplayConfig]::SDC_USE_SUPPLIED_DISPLAY_CONFIG -bor [DisplayConfig]::SDC_ALLOW_CHANGES
    if (-not $Validate) { $picked = $picked -bor [DisplayConfig]::SDC_SAVE_TO_DATABASE }
    $second = [DisplayConfig]::Set($paths, $picked)
    if ($second -ne 0) { throw "Windows refused $Value (codes $first, $second)" }
}

function Find-Active([string] $Id) {
    $monitor = @(Read-Monitors | Where-Object { $_.Id -eq $Id }) | Select-Object -First 1
    if ($null -eq $monitor) { throw "No connected monitor has the id $Id" }
    if (-not $monitor.Active -or $monitor.Gdi -eq '') { throw "$($monitor.Name) is off" }
    $monitor
}

# CDS_TEST when only asking Windows, otherwise the flags the change uses
function Get-ChangeFlags([bool] $Validate, [uint32] $Flags) {
    if ($Validate) { return [DisplayConfig]::CDS_TEST }
    $Flags
}

function Send-Mode([string] $Gdi, $Mode, [uint32] $Flags, [string] $What) {
    $result = [DisplayConfig]::ChangeSettings($Gdi, $Mode, $Flags)
    if ($result -ne 0) { throw "Windows couldn't set $What (code $result)" }
}

# Resolution and refresh rate, until keep saves them or revert or the timer puts the old ones back. Track is false
# when the change is itself a revert
function Set-Mode($Monitor, [string] $Value, [string] $Label, [bool] $Validate, [bool] $Track) {
    if ($Value -notmatch '^(\d+)x(\d+)@(\d+)$') { throw "mode needs WIDTHxHEIGHT@RATE, such as 2560x1440@144, not '$Value'" }
    $width = [int]$Matches[1]
    $height = [int]$Matches[2]
    $rate = [int]$Matches[3]
    $display = Read-Display $Monitor
    $entry = @($display.modes | Where-Object { $_.width -eq $width -and $_.height -eq $height }) | Select-Object -First 1
    if ($null -eq $entry) { throw "$($Monitor.Name) has no ${width}x$height mode" }
    if ($entry.rates -notcontains $rate) { throw "$($Monitor.Name) has no $rate Hz at ${width}x$height" }
    if ($Track) { Assert-NothingPending }
    $current = [DisplayConfig]::GetSettings($Monitor.Gdi, [DisplayConfig]::ENUM_CURRENT_SETTINGS)
    $mode = [DisplayConfig]::Sized($current, [uint32]$width, [uint32]$height, [uint32]$rate)
    $what = "${width}x$height at $rate Hz on $($Monitor.Name)"
    if ($Validate -or -not $Track) {
        Send-Mode $Monitor.Gdi $mode (Get-ChangeFlags $Validate 0) $what
        return
    }
    if ($Label -eq '') { $Label = "${width}x$height at $rate Hz" }
    $back = @('mode', $Monitor.Id, ('{0}x{1}@{2}' -f $display.mode.width, $display.mode.height, $display.mode.rate))
    $token = Start-Pending $Monitor $Label $back
    try { Send-Mode $Monitor.Gdi $mode 0 $what }
    catch { Remove-Pending $token; throw }
}

# Orientation, until keep or revert or the timer puts the old one back
function Set-Rotation($Monitor, [string] $Value, [string] $Label, [bool] $Validate, [bool] $Track) {
    $orientations = @{ '0' = 0; '90' = 1; '180' = 2; '270' = 3 }
    if (-not $orientations.ContainsKey($Value)) { throw "rotate needs 0, 90, 180 or 270, not '$Value'" }
    if ($Track) { Assert-NothingPending }
    $current = [DisplayConfig]::GetSettings($Monitor.Gdi, [DisplayConfig]::ENUM_CURRENT_SETTINGS)
    $mode = [DisplayConfig]::Rotated($current, [uint32]$orientations[$Value])
    $what = "a rotation of $Value degrees on $($Monitor.Name)"
    if ($Validate -or -not $Track) {
        Send-Mode $Monitor.Gdi $mode (Get-ChangeFlags $Validate 0) $what
        return
    }
    if ($Label -eq '') { $Label = "Rotation $Value" }
    $back = @('rotate', $Monitor.Id, [string]([int]$current.displayOrientation * 90))
    $token = Start-Pending $Monitor $Label $back
    try { Send-Mode $Monitor.Gdi $mode 0 $what }
    catch { Remove-Pending $token; throw }
}

# Saves the monitor's mode exactly as it is now, and ends its pending change
function Save-Settings($Monitor, [bool] $Validate) {
    $pending = Get-PendingFor $Monitor
    $mode = [DisplayConfig]::Whole([DisplayConfig]::GetSettings($Monitor.Gdi, [DisplayConfig]::ENUM_CURRENT_SETTINGS))
    Send-Mode $Monitor.Gdi $mode (Get-ChangeFlags $Validate ([DisplayConfig]::CDS_UPDATEREGISTRY)) "the settings of $($Monitor.Name)"
    if (-not $Validate) { Remove-Pending $pending.token }
}

# Returns every display to the configuration Windows has saved
function Restore-Saved([bool] $Validate) {
    $result = [DisplayConfig]::Restore($Validate)
    if ($result -ne 0) { throw "Windows couldn't put back the saved display settings (code $result)" }
}

# Puts back what the monitor had before its pending change, unsaved, and ends the pending change
function Restore-Settings($Monitor, [bool] $Validate) {
    $pending = Get-PendingFor $Monitor
    if ($Validate) {
        $revert = @($pending.revert)
        if ($revert[0] -eq 'check') { $revert = @($revert | Select-Object -Skip 1) }
        Invoke-Change $revert[0] @($revert | Select-Object -Skip 1) $true $false
        return
    }
    Remove-Pending $pending.token
    Invoke-Revert $pending
}

function Set-Hdr($Monitor, [string] $Value, [bool] $Validate) {
    if ($Value -ne 'on' -and $Value -ne 'off') { throw "hdr needs on or off, not '$Value'" }
    $hdr = [DisplayConfig]::GetHdr($Monitor.Target.adapterId, $Monitor.Target.id)
    if (-not $hdr.Supported) { throw "$($Monitor.Name) doesn't support HDR" }
    if ($Validate) { return }
    $result = [DisplayConfig]::SetHdr($Monitor.Target.adapterId, $Monitor.Target.id, $Value -eq 'on')
    if ($result -ne 0) { throw "Windows couldn't turn HDR $Value on $($Monitor.Name) (code $result)" }
}

# Makes the monitor the main display: it moves to 0,0 and every other display moves by the same amount, all saved and
# applied together. A check asks SetDisplayConfig whether the whole moved layout would work and changes nothing. If a
# real change fails part-way, every display's position is written back before the error is thrown
function Set-Main($Monitor, [bool] $Validate) {
    $mainMode = [DisplayConfig]::GetSettings($Monitor.Gdi, [DisplayConfig]::ENUM_CURRENT_SETTINGS)
    if ($Validate) {
        $config = [DisplayConfig]::Query([DisplayConfig]::QDC_ONLY_ACTIVE_PATHS)
        $path = @($config.Paths | Where-Object { (Get-Key $_.targetInfo) -eq $Monitor.TargetKey }) | Select-Object -First 1
        if ($null -eq $path) { throw "$($Monitor.Name) is off" }
        $index = $path.sourceInfo.modeInfoIdx
        if ($index -ge $config.Modes.Count -or $config.Modes[$index].infoType -ne [DisplayConfig]::MODE_SOURCE) {
            throw "Windows has no position for $($Monitor.Name)"
        }
        $source = $config.Modes[$index]
        $result = [DisplayConfig]::ValidateMoved($config, $source.positionX, $source.positionY)
        if ($result -ne 0) { throw "Windows wouldn't make $($Monitor.Name) the main display (code $result)" }
        return
    }
    $sources = @(Read-Monitors | Where-Object { $_.Active -and $_.Gdi -ne '' } | ForEach-Object { $_.Gdi } |
        Sort-Object -Unique)
    # Every display's position now, so a failure can put them back
    $originals = @{}
    foreach ($gdi in $sources) { $originals[$gdi] = [DisplayConfig]::GetSettings($gdi, [DisplayConfig]::ENUM_CURRENT_SETTINGS) }
    $pending = [DisplayConfig]::CDS_UPDATEREGISTRY -bor [DisplayConfig]::CDS_NORESET
    try {
        foreach ($gdi in $sources) {
            $current = $originals[$gdi]
            $mode = [DisplayConfig]::Moved($current, $current.positionX - $mainMode.positionX, $current.positionY - $mainMode.positionY)
            $flags = $pending
            if ($gdi -eq $Monitor.Gdi) { $flags = $flags -bor [DisplayConfig]::CDS_SET_PRIMARY }
            $what = if ($gdi -eq $Monitor.Gdi) { "$($Monitor.Name) as the main display" } else { "the position of $gdi for $($Monitor.Name) as the main display" }
            Send-Mode $gdi $mode $flags $what
        }
        $result = [DisplayConfig]::ApplyPending()
        if ($result -ne 0) { throw "Windows couldn't make $($Monitor.Name) the main display (code $result)" }
    }
    catch {
        $failure = $_
        # Best effort: write each original position back, then apply once; errors here are ignored
        foreach ($gdi in $sources) {
            try {
                $original = $originals[$gdi]
                $back = [DisplayConfig]::Moved($original, $original.positionX, $original.positionY)
                # The display that was at 0,0 was the main display; flag it main again
                $flags = $pending
                if ($original.positionX -eq 0 -and $original.positionY -eq 0) { $flags = $flags -bor [DisplayConfig]::CDS_SET_PRIMARY }
                [void][DisplayConfig]::ChangeSettings($gdi, $back, $flags)
            }
            catch { }
        }
        try { [void][DisplayConfig]::ApplyPending() } catch { }
        throw $failure
    }
}

# One of the commands in $changes, on the monitor its first argument names
function Invoke-Change([string] $Name, [string[]] $Arguments, [bool] $Validate, [bool] $Track = $true) {
    if ($null -eq $Arguments) { $Arguments = @() }
    if ($Name -eq 'restore') { Restore-Saved $Validate; return }
    if ($Arguments.Count -lt 1 -or $Arguments[0] -eq '') { throw "$Name needs a monitor id" }
    $monitor = Find-Active $Arguments[0]
    $value = if ($Arguments.Count -gt 1) { $Arguments[1] } else { '' }
    $label = if ($Arguments.Count -gt 2) { $Arguments[2] } else { '' }
    switch ($Name) {
        'mode' { Set-Mode $monitor $value $label $Validate $Track }
        'rotate' { Set-Rotation $monitor $value $label $Validate $Track }
        'keep' { Save-Settings $monitor $Validate }
        'revert' { Restore-Settings $monitor $Validate }
        'hdr' { Set-Hdr $monitor $value $Validate }
        'main' { Set-Main $monitor $Validate }
    }
}

function Get-Layout([string[]] $Arguments, [string] $Name) {
    if ($null -eq $Arguments -or $Arguments.Count -eq 0 -or $Arguments[0] -eq '') {
        throw "$Name needs a layout: extend, clone, only:ID, only:main or custom:ID,ID"
    }
    $Arguments[0]
}

try {
    Add-Type -TypeDefinition $displayConfig
    $arguments = @(if ($null -ne $Rest) { $Rest })
    if ($Command -eq 'watch') {
        if ($arguments.Count -lt 1) { throw 'watch needs a token' }
        Invoke-Watch $arguments[0]
        exit 0
    }
    if ($Command -eq 'set') {
        Invoke-Layout (Get-Layout $arguments 'set') $false
    }
    elseif ($Command -eq 'check') {
        if ($arguments.Count -gt 0 -and $changes -contains $arguments[0]) {
            Invoke-Change $arguments[0] @($arguments | Select-Object -Skip 1) $true
        }
        else {
            Invoke-Layout (Get-Layout $arguments 'check') $true
        }
    }
    elseif ($Command -ne 'list') {
        Invoke-Change $Command $arguments $false
    }
    Get-State | ConvertTo-Json -Depth 8 -Compress
    exit 0
}
catch {
    [Console]::Error.WriteLine((ConvertTo-Json -Compress -InputObject @{ error = $_.Exception.Message }))
    exit 1
}
