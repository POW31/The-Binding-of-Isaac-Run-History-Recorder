# RunArchive F8 bridge (named pipe version).
# The mod opens \\.\pipe\RunArchiveF8_<hash> and writes one byte when F8 is pressed;
# this hidden watcher reads that byte and opens viewer.html. No files are polled, no
# heartbeat files are touched. When the game exits, its pipe handle closes, ReadByte
# returns -1 and the watcher exits immediately (no leftover background process).

$ErrorActionPreference = 'SilentlyContinue'
try {
    $dir = $PSScriptRoot
    if (-not $dir) { $dir = Split-Path -Parent $MyInvocation.MyCommand.Path }
    $dir = $dir.TrimEnd('\')
    $low = $dir.ToLowerInvariant()
    $h = 0
    foreach ($ch in $low.ToCharArray()) { $h = ($h * 31 + [int]$ch) -band 0x7fffffff }

    $created = $false
    $mutex = New-Object System.Threading.Mutex($true, ('Local\RunArchiveF8_' + $h), [ref]$created)
    if (-not $created) { exit 0 }

    $pipeName = 'RunArchiveF8_' + $h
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
