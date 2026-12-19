[CmdletBinding()]
param([switch]$WithVelopack)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\scripts\Package-ReleaseInstaller.ps1') -FunctionsOnly
$packArtifacts=${function:New-InstallerArtifacts}
$uploads=[Collections.Generic.List[string]]::new()
$uploadArguments=[Collections.Generic.List[string[]]]::new()

function Get-InstallerRelease([string]$ReleaseTag,[string]$Repo) {
    return [pscustomobject]@{tagName=$ReleaseTag;assets=@($releaseAssets | ForEach-Object { [pscustomobject]@{name=$_} })}
}
function Invoke-InstallerGh([string[]]$Arguments) {
    if ($Arguments[1] -eq 'upload') {
        $name=[IO.Path]::GetFileName($Arguments[3])
        if ($failZipUpload -and $name -eq $zipName) { throw 'Fixture ZIP upload failed.' }
        $uploads.Add($name)
        $uploadArguments.Add($Arguments)
        if ($name -eq $zipName) { [IO.File]::Copy($Arguments[3],(Join-Path $script:work 'uploaded.zip'),$true) }
    } elseif ($Arguments[1] -eq 'download') {
        $name=$Arguments[[Array]::IndexOf($Arguments,'--pattern')+1]
        $destination=Join-Path $Arguments[[Array]::IndexOf($Arguments,'--dir')+1] $name
        if ($name -eq $zipName) { [IO.File]::Copy($releaseZip,$destination) }
        else { [IO.File]::WriteAllText($destination,'existing artifact') }
    } else { throw "Unexpected GitHub command: $Arguments" }
}
function New-InstallerArtifacts([string]$Toolkit,[string]$Version,[string]$Output) {
    $script:buildCount++
    $script:packagedToolkit=$Toolkit
    [void][IO.Directory]::CreateDirectory($Output)
    foreach ($name in 'Drewski-Replay-Tools-Setup.exe','DrewskiReplayTools-1.2.3-full.nupkg',
        'releases.win.json','RELEASES') {
        [IO.File]::WriteAllText((Join-Path $Output $name),'fixture')
    }
    New-PortableInstallerZip $generatedZip (Join-Path $Output $zipName) $Version
}
function Reset-ReleaseFixture([bool]$Portable,[bool]$Installed) {
    $script:releaseZip=if ($Portable) { $portableZip } else { $legacyZip }
    $script:releaseAssets=[Collections.Generic.List[string]]::new()
    $releaseAssets.Add($zipName)
    if ($Installed) {
        foreach ($name in 'DrewskiReplayTools-1.2.3-full.nupkg','releases.win.json','Drewski-Replay-Tools-Setup.exe') {
            $releaseAssets.Add($name)
        }
    }
    $uploads.Clear();$uploadArguments.Clear()
    $script:buildCount=0;$script:failZipUpload=$false
}
function Assert-Uploads([string[]]$Expected) {
    if (($uploads -join ',') -cne ($Expected -join ',')) { throw "Unexpected release uploads: $uploads" }
    foreach ($arguments in $uploadArguments) {
        $name=[IO.Path]::GetFileName($arguments[3])
        if (($arguments -contains '--clobber') -ne ($name -eq $zipName)) {
            throw "Only the portable ZIP may overwrite an existing release asset: $arguments"
        }
    }
}
function Assert-Failure([scriptblock]$Action,[string]$Message) {
    try { & $Action } catch {
        if ($_.Exception.Message -notlike "*$Message*") { throw }
        return
    }
    throw "Expected failure: $Message"
}

$work=Join-Path ([IO.Path]::GetTempPath()) ('Drewski-release-test-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($work)
try {
    Add-Type -AssemblyName System.IO.Compression,System.IO.Compression.FileSystem
    $zipName='Drewski-Replay-Tools-Windows-x64.zip'
    $payload=Join-Path $work 'staging\Drewski Replay Tools'
    foreach ($name in 'Drewski Replay Tools.exe','Velopack.dll','Newtonsoft.Json.dll',
        'docs\Third-party notices.md','Support\runtime\node.exe','Support\producer\Convert-Replay.ps1',
        'Support\recorder\Install-Recorder.ps1','viewer\@DrewskiReplayMod\addons\dr_portable.pbo','Start here.txt') {
        $file=Join-Path $payload $name
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
        [IO.File]::WriteAllText($file,'toolkit fixture: '+$name)
    }
    $legacyZip=Join-Path $work 'legacy.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $work 'staging'),$legacyZip)
    $generated=Join-Path $work 'generated'
    [void][IO.Directory]::CreateDirectory($generated)
    Copy-Item -LiteralPath $payload -Destination (Join-Path $generated 'current') -Recurse
    foreach ($name in '.portable','Update.exe','Drewski Replay Tools.exe') {
        [IO.File]::WriteAllText((Join-Path $generated $name),'portable fixture: '+$name)
    }
    $manifest=Join-Path $generated 'current\sq.version'
    $manifestXml='<package><metadata><id>DrewskiReplayTools</id><version>1.2.3</version></metadata></package>'
    [IO.File]::WriteAllText($manifest,$manifestXml)
    $generatedZip=Join-Path $work 'generated.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory($generated,$generatedZip)
    $portableZip=Join-Path $work 'portable.zip'
    New-PortableInstallerZip $generatedZip $portableZip '1.2.3'
    $extracted=Expand-InstallerToolkit $portableZip (Join-Path $work 'portable-check') '1.2.3' -RequirePortable
    if ([IO.Path]::GetFileName($extracted) -cne 'current' -or
        (Get-FileHash -LiteralPath (Join-Path $extracted 'Drewski Replay Tools.exe')).Hash -ne
        (Get-FileHash -LiteralPath (Join-Path $payload 'Drewski Replay Tools.exe')).Hash) {
        throw 'The portable ZIP must preserve the payload inside current, separate from its launcher.'
    }
    Assert-Failure { Expand-InstallerToolkit $portableZip (Join-Path $work 'wrong-version') '1.2.4' } 'manifest does not match'
    Assert-Failure { Expand-InstallerToolkit $legacyZip (Join-Path $work 'not-portable') '1.2.3' -RequirePortable } 'did not produce a portable ZIP'
    [IO.File]::Delete((Join-Path $generated 'Update.exe'))
    $brokenZip=Join-Path $work 'broken.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory($generated,$brokenZip)
    Assert-Failure { New-PortableInstallerZip $brokenZip (Join-Path $work 'broken-portable.zip') '1.2.3' } "missing 'Update.exe'"
    Write-Output 'PASS: Portable ZIP keeps its launcher, marker, updater, version manifest and intact toolkit payload.'

    Reset-ReleaseFixture $false $false
    Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work
    Assert-Uploads @('DrewskiReplayTools-1.2.3-full.nupkg','releases.win.json',$zipName,'Drewski-Replay-Tools-Setup.exe')
    [void](Expand-InstallerToolkit (Join-Path $work 'uploaded.zip') (Join-Path $work 'uploaded-check') '1.2.3' -RequirePortable)
    Write-Output 'PASS: New releases upload update artifacts, replace the ZIP, then upload setup last; legacy RELEASES is excluded.'

    Reset-ReleaseFixture $false $true
    Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work
    Assert-Uploads @($zipName)
    Write-Output 'PASS: Existing installer releases upgrade only the ZIP, preserving the original setup, full package and feed.'

    Reset-ReleaseFixture $true $true
    Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work
    Assert-Uploads @()
    if ($buildCount -ne 0) { throw 'A complete portable release must not be repackaged.' }
    Write-Output 'PASS: Complete portable releases are a no-op.'

    Reset-ReleaseFixture $true $false
    Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work
    Assert-Uploads @('DrewskiReplayTools-1.2.3-full.nupkg','releases.win.json','Drewski-Replay-Tools-Setup.exe')
    if ([IO.Path]::GetFileName($packagedToolkit) -cne 'current') { throw 'Portable reruns must package current, not the launcher.' }
    Write-Output 'PASS: Reruns without setup package current and leave the already-portable ZIP intact.'

    Reset-ReleaseFixture $false $true
    [void]$releaseAssets.Remove('releases.win.json')
    Assert-Failure { Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work } 'missing update artifact'
    Assert-Uploads @()
    Reset-ReleaseFixture $true $true
    [void]$releaseAssets.Remove('releases.win.json')
    Assert-Failure { Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work } 'missing its update artifacts'
    Assert-Uploads @()
    Reset-ReleaseFixture $false $false
    $releaseAssets.Add('DrewskiReplayTools-1.2.3-full.nupkg')
    Assert-Failure { Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work } 'Conflicting release artifact'
    Assert-Uploads @()
    Reset-ReleaseFixture $false $false
    $script:failZipUpload=$true
    Assert-Failure { Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work } 'Fixture ZIP upload failed'
    Assert-Uploads @('DrewskiReplayTools-1.2.3-full.nupkg','releases.win.json')
    Write-Output 'PASS: Missing/conflicting update artifacts and failed ZIP uploads cannot mark the release complete.'

    if ($WithVelopack) {
        $root=(Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
        foreach ($name in 'Drewski Replay Tools.exe','Velopack.dll','Newtonsoft.Json.dll') {
            Copy-Item -LiteralPath (Join-Path $root $name) -Destination (Join-Path $payload $name) -Force
        }
        & $packArtifacts $payload '1.2.3' (Join-Path $work 'vpk-1.2.3')
        & $packArtifacts $payload '1.2.4' (Join-Path $work 'vpk-1.2.4')
        $current=Expand-InstallerToolkit (Join-Path $work "vpk-1.2.3\$zipName") (Join-Path $work 'real-portable') '1.2.3' -RequirePortable
        $source=Join-Path $work 'PortableChecks.cs'
        [IO.File]::WriteAllText($source,@'
using System;
using Velopack;
internal static class PortableChecks {
    static int Main(string[] args) {
        try {
            VelopackApp.Build().SetAutoApplyOnStartup(false).Run();
            var manager=new UpdateManager(args[0]);
            if(!manager.IsInstalled || !manager.IsPortable || manager.CurrentVersion.ToString()!="1.2.3")
                throw new InvalidOperationException("Velopack did not recognize the portable installation.");
            var update=manager.CheckForUpdatesAsync().GetAwaiter().GetResult();
            if(update==null || update.TargetFullRelease.Version.ToString()!="1.2.4")
                throw new InvalidOperationException("The portable app did not detect the newer release.");
            manager.DownloadUpdatesAsync(update).GetAwaiter().GetResult();
            if(manager.UpdatePendingRestart==null || manager.UpdatePendingRestart.Version.ToString()!="1.2.4")
                throw new InvalidOperationException("The portable update is not ready to apply.");
            Console.WriteLine("PASS: Real Velopack portable installation detects and downloads a newer update.");
            return 0;
        } catch(Exception e) { Console.Error.WriteLine(e); return 1; }
    }
}
'@)
        $framework=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
        $exe=Join-Path $current 'PortableChecks.exe'
        & (Join-Path $framework 'csc.exe') /nologo /target:exe /platform:x64 "/reference:$current\Velopack.dll" "/out:$exe" $source
        if ($LASTEXITCODE -ne 0) { throw 'Portable updater check compilation failed.' }
        & $exe (Join-Path $work 'vpk-1.2.4')
        if ($LASTEXITCODE -ne 0) { throw 'Portable updater check failed.' }
    }
} finally { Remove-Item -LiteralPath $work -Recurse -Force }
