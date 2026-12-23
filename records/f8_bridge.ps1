# RunArchive F8 bridge (named pipe version).
# The mod opens \\.\pipe\RunArchiveF8Bridge and writes one byte when F8 is pressed;
# this hidden watcher reads that byte and opens viewer.html. No files are polled.
#
# Self-exit rules (Steam must never see the game as still running):
#   * pipe closed / EOF (the game exited after connecting) -> exit
#   * game process (isaac-ng) not running -> exit, even if the game never pressed F8
#     (previously WaitForConnection blocked forever when F8 was never pressed)
# Fixed pipe/mutex name: works regardless of install folder name or path casing.

$ErrorActionPreference = 'SilentlyContinue'
try {
    $dir = $PSScriptRoot
    if (-not $dir) { $dir = Split-Path -Parent $MyInvocation.MyCommand.Path }
    $dir = $dir.TrimEnd('\')

    # Only one watcher at a time; if a previous one is still shutting down, wait briefly for it.
    $got = $false
    $mutex = $null
    try {
        $mutex = New-Object System.Threading.Mutex($false, 'Local\RunArchiveF8Bridge')
        try { $got = $mutex.WaitOne(3000) } catch { $got = $true }   # abandoned mutex => acquired
    } catch { $got = $true }
    if (-not $got) { exit 0 }

    $pipeName = 'RunArchiveF8Bridge'
    $viewer = Join-Path $dir 'viewer.html'
    $trace = Join-Path $dir '.f8_trace'

    function Test-GameAlive {
        return [bool](Get-Process -Name 'isaac-ng' -ErrorAction SilentlyContinue)
    }
    # Started while the game is not running (manual run / leftover launch): do nothing.
    if (-not (Test-GameAlive)) { exit 0 }

    # Asynchronous option is required for BeginWaitForConnection / BeginRead.
    $server = New-Object System.IO.Pipes.NamedPipeServerStream($pipeName, [System.IO.Pipes.PipeDirection]::In, 1, [System.IO.Pipes.PipeTransmissionMode]::Byte, [System.IO.Pipes.PipeOptions]::Asynchronous)
    try {
        # Wait for the game to connect (may take a whole run) but poll every second so we
        # notice when the game exits without ever pressing F8.
        $ar = $server.BeginWaitForConnection([System.AsyncCallback]$null, [object]$null)
        while (-not $ar.IsCompleted) {
            if (-not (Test-GameAlive)) { $server.Dispose(); exit 0 }
            if ($ar.AsyncWaitHandle.WaitOne(1000)) { break }
        }
        $server.EndWaitForConnection($ar)

        # Once connected, the game's pipe handle closes when it exits, so ReadByte returns
        # -1 and the watcher exits immediately. (Blocking ReadByte is used on purpose:
        # BeginRead on this stream returned 0 right after connect in testing.)
        while ($true) {
            $b = $server.ReadByte()
            if ($b -lt 0) { break }
            $at = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
            $sw = [System.Diagnostics.Stopwatch]::StartNew()
            if ([System.IO.File]::Exists($viewer)) {
                Start-Process -FilePath $viewer
            }
            $sw.Stop()
            try {
                [System.IO.File]::WriteAllText($trace, ("atMs={0} startMs={1}" -f $at, $sw.ElapsedMilliseconds))
            } catch { }
        }
    } finally {
        try { $server.Dispose() } catch { }
    }
} catch { }
