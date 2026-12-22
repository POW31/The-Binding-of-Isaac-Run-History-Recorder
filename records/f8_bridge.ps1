# RunArchive F8 bridge (named pipe version).
# The mod opens \\.\pipe\RunArchiveF8Bridge and writes one byte when F8 is pressed;
# this hidden watcher reads that byte and opens viewer.html. No files are polled and
# no heartbeat files are touched. When the game exits, its pipe handle closes, ReadByte
# returns -1 and the watcher exits immediately (no leftover background process).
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

    $server = New-Object System.IO.Pipes.NamedPipeServerStream($pipeName, [System.IO.Pipes.PipeDirection]::In, 1, [System.IO.Pipes.PipeTransmissionMode]::Byte, [System.IO.Pipes.PipeOptions]::None)
    $server.WaitForConnection()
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
    $server.Dispose()
} catch { }
