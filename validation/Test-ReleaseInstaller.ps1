[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\scripts\Package-ReleaseInstaller.ps1') -FunctionsOnly
$uploads=[Collections.Generic.List[string]]::new()

function Get-InstallerRelease([string]$ReleaseTag,[string]$Repo) {
    return [pscustomobject]@{tagName=$ReleaseTag;assets=@([pscustomobject]@{name='Drewski-Replay-Tools-Windows-x64.zip'})}
}
function Invoke-InstallerGh([string[]]$Arguments) {
    if ($Arguments[1] -eq 'upload') { $uploads.Add([IO.Path]::GetFileName($Arguments[3])) }
    elseif ($Arguments[1] -ne 'download') { throw "Unexpected GitHub command: $Arguments" }
}
function Expand-InstallerToolkit([string]$Zip,[string]$Destination) {
    [void][IO.Directory]::CreateDirectory($Destination)
    return $Destination
}
function New-InstallerArtifacts([string]$Toolkit,[string]$Version,[string]$Output) {
    [void][IO.Directory]::CreateDirectory($Output)
    foreach ($name in 'Drewski-Replay-Tools-Setup.exe','DrewskiReplayTools-1.2.3-full.nupkg',
        'releases.win.json','RELEASES','DrewskiReplayTools-1.2.3-Portable.zip') {
        [IO.File]::WriteAllText((Join-Path $Output $name),'fixture')
    }
}

$work=Join-Path ([IO.Path]::GetTempPath()) ('Drewski-release-test-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($work)
try {
    Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work
    $expected=@('DrewskiReplayTools-1.2.3-full.nupkg','releases.win.json','Drewski-Replay-Tools-Setup.exe')
    if (($uploads -join ',') -cne ($expected -join ',')) { throw "Unexpected release uploads: $uploads" }
    Write-Output 'PASS: Only the full package, modern feed and setup are uploaded; setup is last.'
} finally { Remove-Item -LiteralPath $work -Recurse -Force }
