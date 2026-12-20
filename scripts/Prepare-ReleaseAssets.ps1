[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$ReferenceZip)
$ErrorActionPreference='Stop'
$root=(Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
$archive=[IO.Compression.ZipFile]::OpenRead((Get-Item -LiteralPath $ReferenceZip).FullName)
try {
    $prefix='Drewski Replay Tools/'
    if ($null -ne $archive.GetEntry($prefix+'.portable') -and
        $null -eq $archive.GetEntry($prefix+'Support/runtime/node.exe')) { $prefix+='current/' }
    $assets=@(
        @{Source='Support/runtime/node.exe';Destination='runtime/node.exe';Hash='86fc4785327db5f5c7558dc6156c543b433c313e813a222e088086222ab4afa6'},
        @{Source='Support/runtime/NODE-LICENSE.txt';Destination='runtime/NODE-LICENSE.txt';Hash='ed34dd8e3f0a78dbaf00d0444ce8e285b015b765379c2e17880455f70370f8e9'},
        @{Source='Support/producer/rpt/BellumArchive.exe';Destination='producer/rpt/BellumArchive.exe';Hash='aca7bea363a727ddb80fa13217239ea92ff5831756417cb6031fdf74bde23d23'},
        @{Source='Support/producer/portable/lib/deflate-helper.exe';Destination='producer/portable/lib/deflate-helper.exe';Hash='ce91f01fd819fdbf8a4d3658efa2b93068ec28cb942dcb05aa6c8a7d92e366fc'},
        @{Source='Support/producer/portable/lib/deflate.dll';Destination='producer/portable/lib/deflate.dll';Hash='c9d623d8b5f62992782334307ecd33ea49398f1d5862805cc4471013d9ad5d64'}
    )
    foreach ($item in (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'viewer-hashes.json') -Raw | ConvertFrom-Json)) {
        $relative='viewer/@DrewskiReplayMod/'+$item.path
        $assets+=@{Source=$relative;Destination=$relative;Hash=$item.sha256}
    }
    $hash=[Security.Cryptography.SHA256]::Create()
    try {
        # Validate every input and existing destination before staging any files.
        foreach ($asset in $assets) {
            $name=$prefix+$asset.Source
            $entries=@($archive.Entries | Where-Object { $_.FullName -ieq $name })
            if ($entries.Count -ne 1 -or $entries[0].FullName -cne $name) { throw "Missing or duplicate reference ZIP member: $name" }
            $stream=$entries[0].Open()
            try { $actual=[BitConverter]::ToString($hash.ComputeHash($stream)).Replace('-','') } finally { $stream.Dispose() }
            if ($actual -ine $asset.Hash) { throw "Unrecognized reference asset: $name (SHA-256 $actual)" }
            $destination=Join-Path $root $asset.Destination
            if (Test-Path -LiteralPath $destination) {
                if (!(Test-Path -LiteralPath $destination -PathType Leaf) -or
                    (Get-FileHash -LiteralPath $destination).Hash -ine $asset.Hash) {
                    throw "Different existing release asset: $destination"
                }
            }
        }
        foreach ($asset in $assets) {
            $destination=Join-Path $root $asset.Destination
            if ([IO.File]::Exists($destination)) { continue }
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($destination))
            $temp=$destination+'.'+[guid]::NewGuid().ToString('N')+'.tmp'
            try {
                [IO.Compression.ZipFileExtensions]::ExtractToFile($archive.GetEntry($prefix+$asset.Source),$temp)
                if ((Get-FileHash -LiteralPath $temp).Hash -ine $asset.Hash) { throw "Asset extraction verification failed: $($asset.Source)" }
                [IO.File]::Move($temp,$destination)
            } finally { if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
        }
    } finally { $hash.Dispose() }
} finally { $archive.Dispose() }
Write-Output 'Verified release assets staged. Build the desktop app before packaging.'
