[CmdletBinding()]
param(
    [string]$Tag,
    [string]$Repository=$env:GITHUB_REPOSITORY,
    [string]$Workspace=$env:RUNNER_TEMP,
    [switch]$FunctionsOnly
)
$ErrorActionPreference='Stop'

function Get-InstallerVersion([string]$ReleaseTag) {
    $version=$ReleaseTag -creplace '^v',''
    $number='(?:0|[1-9][0-9]*)'
    $identifier='(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)'
    $semver="\A$number\.$number\.$number(?:-$identifier(?:\.$identifier)*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?\z"
    if ($version -cnotmatch $semver) { throw "Release tag '$ReleaseTag' must be a SemVer such as 1.2.3 or v1.2.3." }
    return $version
}

function Invoke-InstallerGh([string[]]$Arguments) {
    & gh @Arguments
    if ($LASTEXITCODE -ne 0) { throw "GitHub command failed: gh $($Arguments -join ' ')" }
}

function Get-InstallerRelease([string]$ReleaseTag,[string]$Repo) {
    $json=Invoke-InstallerGh @('release','view','--repo',$Repo,'--json','tagName,assets,isDraft,isPrerelease','--',$ReleaseTag)
    return ($json | ConvertFrom-Json)
}

function Expand-InstallerToolkit([string]$Zip,[string]$Destination,[string]$Version,[switch]$RequirePortable) {
    Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
    $base=[IO.Path]::GetFullPath($Destination)+[IO.Path]::DirectorySeparatorChar
    $members=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $archive=[IO.Compression.ZipFile]::OpenRead($Zip)
    try {
        foreach ($entry in $archive.Entries) {
            $name=$entry.FullName.Replace('/','\')
            if (!$name.StartsWith('Drewski Replay Tools\',[StringComparison]::Ordinal) -or $name.Contains(':')) {
                throw "Unexpected ZIP member: $($entry.FullName)"
            }
            foreach ($part in $name.TrimEnd('\').Split('\')) {
                if (!$part -or $part -eq '.' -or $part -eq '..' -or $part.EndsWith('.') -or $part.EndsWith(' ') -or
                    $part -match '^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') {
                    throw "Unsafe ZIP member: $($entry.FullName)"
                }
            }
            $path=[IO.Path]::GetFullPath((Join-Path $Destination $name))
            if (!$path.StartsWith($base,[StringComparison]::OrdinalIgnoreCase) -or !$members.Add($path)) {
                throw "Unsafe or duplicate ZIP member: $($entry.FullName)"
            }
        }
    } finally { $archive.Dispose() }
    [IO.Compression.ZipFile]::ExtractToDirectory($Zip,$Destination)
    $toolkit=Join-Path $Destination 'Drewski Replay Tools'
    $portable=Test-Path -LiteralPath (Join-Path $toolkit '.portable') -PathType Leaf
    if ($RequirePortable -and !$portable) { throw 'Velopack did not produce a portable ZIP.' }
    if ($portable) {
        foreach ($name in 'Update.exe','Drewski Replay Tools.exe','current\sq.version') {
            if (!(Test-Path -LiteralPath (Join-Path $toolkit $name) -PathType Leaf)) {
                throw "The portable ZIP is missing '$name'."
            }
        }
        $toolkit=Join-Path $toolkit 'current'
        $manifest=[xml](Get-Content -LiteralPath (Join-Path $toolkit 'sq.version') -Raw)
        if ($manifest.package.metadata.id -cne 'DrewskiReplayTools' -or
            ($Version -and $manifest.package.metadata.version -cne $Version)) {
            throw 'The portable ZIP manifest does not match this application and release version.'
        }
    }
    foreach ($name in 'Drewski Replay Tools.exe','Velopack.dll','Newtonsoft.Json.dll',
        'docs\Third-party notices.md','Support\runtime\node.exe','Support\producer\Convert-Replay.ps1',
        'Support\recorder\Install-Recorder.ps1','viewer\@DrewskiReplayMod\addons\dr_portable.pbo') {
        if (!(Test-Path -LiteralPath (Join-Path $toolkit $name) -PathType Leaf)) {
            throw "The release ZIP is missing '$name'. Upload a complete toolkit ZIP built with Velopack support."
        }
    }
    return $toolkit
}

function New-PortableInstallerZip([string]$PortableZip,[string]$Destination,[string]$Version) {
    Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
    $source=[IO.Compression.ZipFile]::OpenRead($PortableZip)
    try {
        $target=[IO.Compression.ZipFile]::Open($Destination,[IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($entry in $source.Entries) {
                $copy=$target.CreateEntry('Drewski Replay Tools/'+$entry.FullName,[IO.Compression.CompressionLevel]::Optimal)
                $inputStream=$entry.Open()
                try {
                    $outputStream=$copy.Open()
                    try { $inputStream.CopyTo($outputStream) } finally { $outputStream.Dispose() }
                } finally { $inputStream.Dispose() }
            }
        } finally { $target.Dispose() }
    } finally { $source.Dispose() }
    $check=Join-Path ([IO.Path]::GetTempPath()) ('Drewski-portable-check-'+[guid]::NewGuid().ToString('N'))
    try {
        [void](Expand-InstallerToolkit $Destination $check $Version -RequirePortable)
    } finally {
        if (Test-Path -LiteralPath $check) { Remove-Item -LiteralPath $check -Recurse -Force }
    }
}

function New-InstallerArtifacts([string]$Toolkit,[string]$Version,[string]$Output) {
    if (!(Get-Command dotnet -ErrorAction SilentlyContinue)) { throw 'Install the .NET 10 SDK to run the Velopack packaging CLI.' }
    Push-Location (Join-Path $PSScriptRoot '..')
    try {
        & dotnet tool restore --tool-manifest (Join-Path $PSScriptRoot '..\.config\dotnet-tools.json') --verbosity quiet
        if ($LASTEXITCODE -ne 0) { throw 'Velopack CLI restore failed.' }
        & dotnet tool run vpk -- pack --packId DrewskiReplayTools --packTitle 'Drewski Replay Tools' `
            --packVersion $Version --packDir $Toolkit --mainExe 'Drewski Replay Tools.exe' `
            --runtime win-x64 --framework net472 --delta None --outputDir $Output
        if ($LASTEXITCODE -ne 0) { throw 'Velopack packaging failed. The ZIP must contain an executable with Velopack startup integration.' }
    } finally { Pop-Location }
    $setup=@(Get-ChildItem -LiteralPath $Output -Filter '*-Setup.exe' -File)
    if ($setup.Count -ne 1) { throw 'Velopack did not produce exactly one installer.' }
    $installer=Join-Path $Output 'Drewski-Replay-Tools-Setup.exe'
    [IO.File]::Move($setup[0].FullName,$installer)
    $feed=Join-Path $Output 'releases.win.json'
    if (!(Test-Path -LiteralPath $feed -PathType Leaf)) { throw 'Velopack did not produce the Windows update feed.' }
    $assets=(Get-Content -LiteralPath $feed -Raw | ConvertFrom-Json).Assets
    $full=@($assets | Where-Object { $_.Type -eq 'Full' -and $_.Version -eq $Version })
    if ($full.Count -ne 1 -or !(Test-Path -LiteralPath (Join-Path $Output $full[0].FileName) -PathType Leaf)) {
        throw 'Velopack did not produce the full update package referenced by its feed.'
    }
    $portable=@(Get-ChildItem -LiteralPath $Output -Filter '*-Portable.zip' -File)
    if ($portable.Count -ne 1) { throw 'Velopack did not produce exactly one portable ZIP.' }
    New-PortableInstallerZip $portable[0].FullName (Join-Path $Output 'Drewski-Replay-Tools-Windows-x64.zip') $Version
}

function Invoke-ReleaseInstaller([string]$ReleaseTag,[string]$Repo,[string]$Scratch) {
    if (!$ReleaseTag -or $Repo -notmatch '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { throw 'Supply a release tag and an owner/repository.' }
    $release=Get-InstallerRelease $ReleaseTag $Repo
    $installerName='Drewski-Replay-Tools-Setup.exe'
    $hasInstaller=@($release.assets | Where-Object { $_.name -eq $installerName }).Count -gt 0
    $version=Get-InstallerVersion $release.tagName
    $zipName='Drewski-Replay-Tools-Windows-x64.zip'
    if (@($release.assets | Where-Object { $_.name -eq $zipName }).Count -ne 1) {
        throw "Release '$($release.tagName)' must contain '$zipName'. Upload it, then run this workflow again."
    }
    if (!$Scratch) { $Scratch=[IO.Path]::GetTempPath() }
    $work=Join-Path ([IO.Path]::GetFullPath($Scratch)) ('Drewski-installer-'+[guid]::NewGuid().ToString('N'))
    [void][IO.Directory]::CreateDirectory($work)
    try {
        Invoke-InstallerGh @('release','download',$release.tagName,'--repo',$Repo,'--pattern',$zipName,'--dir',$work)
        $toolkit=Expand-InstallerToolkit (Join-Path $work $zipName) (Join-Path $work 'extracted') $version
        $isPortable=Test-Path -LiteralPath (Join-Path ([IO.Path]::GetDirectoryName($toolkit)) '.portable') -PathType Leaf
        if ($hasInstaller -and $isPortable) {
            if (@($release.assets | Where-Object { $_.name -eq 'releases.win.json' }).Count -ne 1 -or
                @($release.assets | Where-Object { $_.name -like '*-full.nupkg' }).Count -ne 1) {
                throw 'The release has a portable ZIP and installer but is missing its update artifacts.'
            }
            Write-Host "Portable ZIP and installer already exist on $($release.tagName); nothing to do."
            return
        }
        $output=Join-Path $work 'artifacts'
        New-InstallerArtifacts $toolkit $version $output
        $files=@(Get-ChildItem -LiteralPath $output -File | Where-Object {
            $_.Extension -eq '.nupkg' -or $_.Name -eq 'releases.win.json'
        } | Sort-Object Name)
        $release=Get-InstallerRelease $release.tagName $Repo
        foreach ($file in $files) {
            $exists=@($release.assets | Where-Object { $_.name -eq $file.Name }).Count -gt 0
            if ($hasInstaller) {
                if (!$exists) { throw "The existing installer is missing update artifact '$($file.Name)'. Repair the incomplete release before retrying." }
                # Preserve the original installer's feed and package when upgrading only its ZIP.
            } elseif ($exists) {
                $existing=Join-Path $work 'existing'
                [void][IO.Directory]::CreateDirectory($existing)
                Invoke-InstallerGh @('release','download',$release.tagName,'--repo',$Repo,'--pattern',$file.Name,'--dir',$existing)
                if ((Get-FileHash -LiteralPath $file.FullName).Hash -ne (Get-FileHash -LiteralPath (Join-Path $existing $file.Name)).Hash) {
                    throw "Conflicting release artifact '$($file.Name)'. Review/remove incomplete installer artifacts before retrying; existing assets will not be overwritten."
                }
            } else {
                Invoke-InstallerGh @('release','upload',$release.tagName,$file.FullName,'--repo',$Repo)
            }
        }
        if (!$isPortable) {
            Invoke-InstallerGh @('release','upload',$release.tagName,(Join-Path $output $zipName),'--repo',$Repo,'--clobber')
        }
        # Upload the installer last, so its presence marks a completed release.
        if (!$hasInstaller) {
            Invoke-InstallerGh @('release','upload',$release.tagName,(Join-Path $output $installerName),'--repo',$Repo)
        }
        Write-Host "Portable ZIP, installer and update artifacts are ready on $($release.tagName)."
    } finally { Remove-Item -LiteralPath $work -Recurse -Force }
}

if (!$FunctionsOnly) { Invoke-ReleaseInstaller $Tag $Repository $Workspace }
