[CmdletBinding()]
param([switch]$WithVelopack)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\scripts\Package-ReleaseInstaller.ps1') -FunctionsOnly
$packArtifacts=${function:New-InstallerArtifacts}
$assertRootLayout=${function:Assert-InstallerRootLayoutSupport}
function Assert-InstallerRootLayoutSupport([string]$Toolkit) {}
$uploads=[Collections.Generic.List[string]]::new()
$uploadArguments=[Collections.Generic.List[string[]]]::new()
$downloads=[Collections.Generic.List[string]]::new()
$fixturePages=@()
$fixturePrerelease=$false
$fixtureGenerateDelta=$true
$fixtureOmitDeltaFile=$false
$fixtureDownloadFailure=$false
$uploadedFeed=$null

function Get-InstallerRelease([string]$ReleaseTag,[string]$Repo) {
    return [pscustomobject]@{tagName=$ReleaseTag;assets=@($releaseAssets | ForEach-Object { [pscustomobject]@{name=$_} });isPrerelease=$fixturePrerelease}
}
function Invoke-InstallerGh([string[]]$Arguments) {
    if ($Arguments[0] -eq 'api') {
        if (($Arguments -join ' ') -cne 'api --paginate --slurp repos/fixture/repository/releases?per_page=100') {
            throw "Unexpected release listing: $Arguments"
        }
        return (ConvertTo-Json -InputObject $fixturePages -Depth 10)
    }
    if ($Arguments[1] -eq 'upload') {
        $name=[IO.Path]::GetFileName($Arguments[3])
        if ($failZipUpload -and $name -eq $zipName) { throw 'Fixture ZIP upload failed.' }
        $uploads.Add($name)
        $uploadArguments.Add($Arguments)
        if ($name -eq $zipName) { [IO.File]::Copy($Arguments[3],(Join-Path $script:work 'uploaded.zip'),$true) }
        if ($name -eq 'releases.win.json') { $script:uploadedFeed=Get-Content -LiteralPath $Arguments[3] -Raw | ConvertFrom-Json }
    } elseif ($Arguments[1] -eq 'download') {
        $name=$Arguments[[Array]::IndexOf($Arguments,'--pattern')+1]
        $downloads.Add("$($Arguments[2])/$name")
        if ($fixtureDownloadFailure -and $name.EndsWith('.nupkg')) { throw 'Fixture baseline download failed.' }
        $destination=Join-Path $Arguments[[Array]::IndexOf($Arguments,'--dir')+1] $name
        if ($name -eq $zipName) { [IO.File]::Copy($releaseZip,$destination) }
        else { [IO.File]::WriteAllText($destination,'existing artifact') }
    } else { throw "Unexpected GitHub command: $Arguments" }
}
function New-InstallerArtifacts([string]$Toolkit,[string]$Version,[string]$Output,[switch]$RequireDelta) {
    $script:buildCount++
    $script:packagedToolkit=$Toolkit
    [void][IO.Directory]::CreateDirectory($Output)
    foreach ($name in 'Drewski-Replay-Tools-Setup.exe',"DrewskiReplayTools-$Version-full.nupkg",'RELEASES') {
        [IO.File]::WriteAllText((Join-Path $Output $name),'fixture')
    }
    $assets=@([pscustomobject]@{FileName="DrewskiReplayTools-$Version-full.nupkg";Version=$Version;Type='Full'})
    if ($RequireDelta) {
        $name="DrewskiReplayTools-$Version-delta.nupkg"
        [IO.File]::WriteAllText((Join-Path $Output $name),'fixture')
        $assets+=@([pscustomobject]@{FileName=$name;Version=$Version;Type='Delta'})
    }
    [IO.File]::WriteAllText((Join-Path $Output 'releases.win.json'),(ConvertTo-Json -InputObject @{Assets=$assets} -Depth 10))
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
    $uploads.Clear();$uploadArguments.Clear();$downloads.Clear()
    $script:buildCount=0;$script:failZipUpload=$false
    $script:fixturePages=@();$script:fixturePrerelease=$false
    $script:fixtureGenerateDelta=$true;$script:fixtureOmitDeltaFile=$false;$script:fixtureDownloadFailure=$false
    $script:uploadedFeed=$null
}
function New-TestRelease([string]$Version,[bool]$Prerelease=$false,[bool]$Draft=$false,[string]$Feed='releases.win.json') {
    return [pscustomobject]@{
        tag_name="v$Version";prerelease=$Prerelease;draft=$Draft
        assets=@([pscustomobject]@{name="DrewskiReplayTools-$Version-full.nupkg"},[pscustomobject]@{name=$Feed})
    }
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
        'Support\recorder\Install-Recorder.ps1','viewer\@DrewskiReplayMod\addons\dr_portable.pbo','Start here.txt','LICENSE.md') {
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
    $nested=Join-Path $work 'nested\Drewski Replay Tools'
    [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($nested))
    Copy-Item -LiteralPath $generated -Destination $nested -Recurse
    $nestedPortableZip=Join-Path $work 'nested-portable.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $work 'nested'),$nestedPortableZip)
    $portableZip=Join-Path $work 'portable.zip'
    New-PortableInstallerZip $generatedZip $portableZip '1.2.3'
    $archive=[IO.Compression.ZipFile]::OpenRead($portableZip)
    try {
        $members=@($archive.Entries.FullName)
        foreach ($name in 'docs/Third-party notices.md','Support/runtime/node.exe','Support/producer/Convert-Replay.ps1',
            'Support/recorder/Install-Recorder.ps1','viewer/@DrewskiReplayMod/addons/dr_portable.pbo',
            'Start here.txt','LICENSE.md','Velopack.dll','Newtonsoft.Json.dll','Drewski Replay Tools.exe') {
            if ($members -cnotcontains "Drewski Replay Tools/$name") { throw "Toolkit member is not beside the launcher: $name" }
        }
        if (@($members | Where-Object { $_ -cmatch '/current/(?:docs/|Support/|viewer/|Start here\.txt|LICENSE\.md)' }).Count) {
            throw 'Toolkit assets must not be nested in current.'
        }
    } finally { $archive.Dispose() }
    $extracted=Expand-InstallerToolkit $portableZip (Join-Path $work 'portable-check') '1.2.3' -RequirePortable -RequireRootLayout
    if ([IO.Path]::GetFileName($extracted) -cne 'current' -or
        (Get-FileHash -LiteralPath (Join-Path $extracted 'Drewski Replay Tools.exe')).Hash -ne
        (Get-FileHash -LiteralPath (Join-Path $payload 'Drewski Replay Tools.exe')).Hash) {
        throw 'Installer staging must reassemble the app payload in current, separate from its launcher.'
    }
    $portableRoot=[IO.Path]::GetDirectoryName($extracted)
    foreach ($name in 'Start here.txt','LICENSE.md','docs\Third-party notices.md','Support\runtime\node.exe',
        'viewer\@DrewskiReplayMod\addons\dr_portable.pbo','Velopack.dll','Newtonsoft.Json.dll') {
        if ((Get-FileHash -LiteralPath (Join-Path $portableRoot $name)).Hash -ne
            (Get-FileHash -LiteralPath (Join-Path $payload $name)).Hash -or
            (Get-FileHash -LiteralPath (Join-Path $extracted $name)).Hash -ne
            (Get-FileHash -LiteralPath (Join-Path $payload $name)).Hash) {
            throw "Root assets and reassembled installer payload must retain their contents: $name"
        }
    }
    Assert-Failure { Expand-InstallerToolkit $portableZip (Join-Path $work 'wrong-version') '1.2.4' } 'manifest does not match'
    Assert-Failure { Expand-InstallerToolkit $legacyZip (Join-Path $work 'not-portable') '1.2.3' -RequirePortable } 'did not produce a portable ZIP'
    [IO.File]::Delete((Join-Path $generated 'Update.exe'))
    $brokenZip=Join-Path $work 'broken.zip'
    [IO.Compression.ZipFile]::CreateFromDirectory($generated,$brokenZip)
    Assert-Failure { New-PortableInstallerZip $brokenZip (Join-Path $work 'broken-portable.zip') '1.2.3' } "missing 'Update.exe'"
    Assert-Failure { Expand-InstallerToolkit $nestedPortableZip (Join-Path $work 'nested-check') '1.2.3' -RequireRootLayout } 'beside its launcher'
    $collisionZip=Join-Path $work 'collision.zip'
    [IO.File]::Copy($generatedZip,$collisionZip)
    $archive=[IO.Compression.ZipFile]::Open($collisionZip,[IO.Compression.ZipArchiveMode]::Update)
    try { [void]$archive.CreateEntry('Start here.txt') } finally { $archive.Dispose() }
    Assert-Failure { New-PortableInstallerZip $collisionZip (Join-Path $work 'collision-portable.zip') '1.2.3' } 'Duplicate portable ZIP member'
    Write-Output 'PASS: Toolkit assets stay beside the launcher with intact contents; current holds the app runtime and staging reassembles the installer payload.'

    Reset-ReleaseFixture $false $false
    Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work
    Assert-Uploads @('DrewskiReplayTools-1.2.3-full.nupkg','releases.win.json',$zipName,'Drewski-Replay-Tools-Setup.exe')
    [void](Expand-InstallerToolkit (Join-Path $work 'uploaded.zip') (Join-Path $work 'uploaded-check') '1.2.3' -RequirePortable)
    Write-Output 'PASS: New releases upload update artifacts, replace the ZIP, then upload setup last; legacy RELEASES is excluded.'

    Reset-ReleaseFixture $false $true
    $fixturePages=@(@((New-TestRelease '1.2.2')))
    Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work
    Assert-Uploads @($zipName)
    if (@($downloads | Where-Object { $_.EndsWith('-full.nupkg') }).Count) { throw 'ZIP-only migration must not generate new deltas.' }
    Write-Output 'PASS: Existing installer releases upgrade only the ZIP, preserving the original setup, full package and feed.'

    Reset-ReleaseFixture $true $true
    $releaseZip=$nestedPortableZip
    Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work
    Assert-Uploads @($zipName)
    [void](Expand-InstallerToolkit (Join-Path $work 'uploaded.zip') (Join-Path $work 'migrated-check') '1.2.3' -RequirePortable -RequireRootLayout)
    Write-Output 'PASS: Older nested portable releases upgrade their ZIP without replacing their existing installer or update artifacts.'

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

    Set-Item -LiteralPath Function:\New-InstallerArtifacts -Value $packArtifacts
    function dotnet {
        $arguments=@($args)
        $global:LASTEXITCODE=0
        if ($arguments[1] -eq 'restore') { return }
        if (($arguments[0..3] -join ' ') -cne 'tool run vpk pack') { throw "Unexpected dotnet command: $arguments" }
        if ($arguments[([Array]::IndexOf($arguments,'--delta')+1)] -cne 'BestSpeed') { throw 'Delta generation must be enabled.' }
        $script:buildCount++
        $output=$arguments[([Array]::IndexOf($arguments,'--outputDir')+1)]
        $version=$arguments[([Array]::IndexOf($arguments,'--packVersion')+1)]
        $assets=@(Get-ChildItem -LiteralPath $output -Filter '*.nupkg' -File | ForEach-Object {
            [pscustomobject]@{FileName=$_.Name;Version=($_.Name -creplace '^DrewskiReplayTools-|-full\.nupkg$','');Type='Full'}
        })
        $hasBaseline=$assets.Count -gt 0
        $assets+=@([pscustomobject]@{FileName="DrewskiReplayTools-$version-full.nupkg";Version=$version;Type='Full'})
        if ($hasBaseline -and $fixtureGenerateDelta) {
            $assets+=@([pscustomobject]@{FileName="DrewskiReplayTools-$version-delta.nupkg";Version=$version;Type='Delta'})
        }
        foreach ($name in @('DrewskiReplayTools-Setup.exe','RELEASES') + @($assets.FileName)) {
            if ($fixtureOmitDeltaFile -and $name.EndsWith('-delta.nupkg')) { continue }
            [IO.File]::WriteAllText((Join-Path $output $name),'fixture')
        }
        [IO.File]::WriteAllText((Join-Path $output 'releases.win.json'),(ConvertTo-Json -InputObject @{Assets=$assets} -Depth 10))
        [IO.File]::Copy($generatedZip,(Join-Path $output "DrewskiReplayTools-$version-Portable.zip"))
    }

    Reset-ReleaseFixture $false $false
    $fixturePages=@(
        @((New-TestRelease '1.2.3'),(New-TestRelease '2.0.0'),(New-TestRelease '1.2.4-beta.1' $true)),
        @((New-TestRelease '1.2.2'),(New-TestRelease '1.2.1'),(New-TestRelease '1.2.3-beta.1' $true),
            (New-TestRelease '1.2.3-beta.2' $false $true),(New-TestRelease '1.2.3-beta.3' $false $false 'releases.osx.json'))
    )
    Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work
    if (($downloads -join ',') -cne "v1.2.3/$zipName,v1.2.2/DrewskiReplayTools-1.2.2-full.nupkg") {
        throw "The newest earlier stable Windows package must seed delta generation: $downloads"
    }
    Assert-Uploads @('DrewskiReplayTools-1.2.3-delta.nupkg','DrewskiReplayTools-1.2.3-full.nupkg','releases.win.json',$zipName,'Drewski-Replay-Tools-Setup.exe')
    if (@($uploadedFeed.Assets).Count -ne 2 -or @($uploadedFeed.Assets | Where-Object { $_.Version -ne '1.2.3' }).Count) {
        throw 'The uploaded feed must contain only current-version packages.'
    }
    Write-Output 'PASS: Delta and full packages upload with a current-only feed and setup last; the baseline is not uploaded.'

    foreach ($pages in @(@(),@(@((New-TestRelease '1.2.3'),(New-TestRelease '2.0.0'))))) {
        Reset-ReleaseFixture $false $false
        $fixturePages=$pages
        Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work
        Assert-Uploads @('DrewskiReplayTools-1.2.3-full.nupkg','releases.win.json',$zipName,'Drewski-Replay-Tools-Setup.exe')
        if (@($uploadedFeed.Assets).Count -ne 1) { throw 'A release without an earlier base must remain full-only.' }
    }
    Write-Output 'PASS: Releases with no earlier package remain full-only.'

    $fixturePages=@(@((New-TestRelease '1.2.3-beta.2' $true),(New-TestRelease '1.2.3-beta.9' $true)))
    $baseline=Get-InstallerBaseline 'fixture/repository' '1.2.3-beta.10' $true
    if ($baseline.Version -cne '1.2.3-beta.9') { throw 'Prerelease identifiers must compare numerically.' }
    $ordered=@('1.0.0-alpha','1.0.0-alpha.1','1.0.0-alpha.beta','1.0.0-beta','1.0.0-beta.2','1.0.0-beta.11','1.0.0-rc.1','1.0.0','1.0.1','1.10.0')
    for ($i=1; $i -lt $ordered.Count; $i++) {
        if ((Compare-InstallerVersion $ordered[$i-1] $ordered[$i]) -ge 0 -or
            (Compare-InstallerVersion $ordered[$i] $ordered[$i-1]) -le 0) { throw 'Incorrect SemVer precedence.' }
    }
    if ((Compare-InstallerVersion '1.2.3+one' '1.2.3+two') -ne 0) { throw 'Build metadata must not affect precedence.' }
    Write-Output 'PASS: Prerelease bases follow SemVer precedence.'

    Reset-ReleaseFixture $false $false
    $fixturePages=@(@((New-TestRelease '1.2.2')))
    $fixtureGenerateDelta=$false
    Assert-Failure { Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work } 'did not produce a delta update package'
    Assert-Uploads @()
    $fixtureGenerateDelta=$true
    $fixtureOmitDeltaFile=$true
    Assert-Failure { Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work } "did not produce the update package 'DrewskiReplayTools-1.2.3-delta.nupkg'"
    Assert-Uploads @()
    $fixtureOmitDeltaFile=$false
    $fixtureDownloadFailure=$true
    $before=$buildCount
    Assert-Failure { Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work } 'Fixture baseline download failed'
    Assert-Uploads @()
    if ($buildCount -ne $before) { throw 'Baseline download failures must stop packaging.' }
    Write-Output 'PASS: Missing deltas and failed base downloads stop before uploading any artifacts.'
    Remove-Item -LiteralPath Function:\dotnet

    Set-Item -LiteralPath Function:\Assert-InstallerRootLayoutSupport -Value $assertRootLayout
    $framework=Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
    $oldApp=Join-Path $work 'old-app'
    [void][IO.Directory]::CreateDirectory($oldApp)
    $oldSource=Join-Path $work 'OldPaths.cs'
    [IO.File]::WriteAllText($oldSource,'namespace Drewski.Replay { internal static class Paths {} }')
    & (Join-Path $framework 'csc.exe') /nologo /target:library "/out:$oldApp\Drewski Replay Tools.exe" $oldSource
    if ($LASTEXITCODE -ne 0) { throw 'Old app fixture compilation failed.' }
    Assert-Failure { Assert-InstallerRootLayoutSupport $oldApp } 'Rebuild the app and upload a new toolkit ZIP'
    $oldScripts=Join-Path $oldApp 'scripts'
    [void][IO.Directory]::CreateDirectory($oldScripts)
    foreach ($name in 'Package-Windows.ps1','Package-ReleaseInstaller.ps1') {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot "..\scripts\$name") -Destination $oldScripts
    }
    $staleZip=Join-Path $work 'stale-toolkit.zip'
    Assert-Failure { & (Join-Path $oldScripts 'Package-Windows.ps1') -DestinationZip $staleZip } 'Rebuild the app and upload a new toolkit ZIP'
    if (Test-Path -LiteralPath $staleZip) { throw 'Stale executables must be rejected before creating a toolkit ZIP.' }
    Assert-InstallerRootLayoutSupport (Join-Path $PSScriptRoot '..')
    Write-Output 'PASS: Current builds support the portable layout; older executables are rejected before toolkit ZIP creation or installer packaging.'

    if ($WithVelopack) {
        $root=(Get-Item -LiteralPath (Join-Path $PSScriptRoot '..')).FullName
        foreach ($name in 'Drewski Replay Tools.exe','Velopack.dll','Newtonsoft.Json.dll') {
            Copy-Item -LiteralPath (Join-Path $root $name) -Destination (Join-Path $payload $name) -Force
        }
        $first=Join-Path $work 'vpk-1.2.3'
        $second=Join-Path $work 'vpk-1.2.4'
        & $packArtifacts $payload '1.2.3' $first
        [void][IO.Directory]::CreateDirectory($second)
        Copy-Item -LiteralPath (Join-Path $first 'DrewskiReplayTools-1.2.3-full.nupkg') -Destination $second
        foreach ($name in 'Start here.txt','docs\Third-party notices.md','Support\producer\Convert-Replay.ps1',
            'viewer\@DrewskiReplayMod\addons\dr_portable.pbo') {
            [IO.File]::WriteAllText((Join-Path $payload $name),'updated toolkit fixture: '+$name)
        }
        & $packArtifacts $payload '1.2.4' $second -RequireDelta
        $feed=Get-Content -LiteralPath (Join-Path $second 'releases.win.json') -Raw | ConvertFrom-Json
        if (@($feed.Assets).Count -ne 2 -or @($feed.Assets | Where-Object { $_.Version -ne '1.2.4' }).Count -or
            @($feed.Assets | Where-Object { $_.Type -eq 'Delta' }).Count -ne 1) { throw 'The real feed must contain only the new full and delta packages.' }
        $realPortable=Join-Path $work 'real-portable'
        [IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $first $zipName),$realPortable)
        $portableRoot=Join-Path $realPortable 'Drewski Replay Tools'
        $current=Join-Path $portableRoot 'current'
        if (Test-Path -LiteralPath (Join-Path $current 'Support')) { throw 'The real portable ZIP must not nest toolkit assets in current.' }
        $source=Join-Path $work 'PortableChecks.cs'
        [IO.File]::WriteAllText($source,@'
using System;
using Velopack;
internal static class PortableChecks {
    static int Main(string[] args) {
        try {
            VelopackApp.Build().SetAutoApplyOnStartup(false).Run();
            var manager=new UpdateManager(args[0]);
            if(!manager.IsInstalled || !manager.IsPortable || manager.CurrentVersion.ToString()!=args[1])
                throw new InvalidOperationException("Velopack did not recognize the portable installation.");
            if(args[1]=="1.2.4") {
                if(manager.CheckForUpdatesAsync().GetAwaiter().GetResult()!=null)
                    throw new InvalidOperationException("The updated portable app should be up to date.");
                Console.WriteLine("PASS: Real Velopack recognizes the applied portable update.");
                return 0;
            }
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
        & $exe $second '1.2.3'
        if ($LASTEXITCODE -ne 0) { throw 'Portable updater check failed.' }
        $package=Join-Path $portableRoot 'packages\DrewskiReplayTools-1.2.4-full.nupkg'
        $updater=Start-Process -FilePath (Join-Path $portableRoot 'Update.exe') `
            -ArgumentList ('apply --norestart --silent --package "'+$package+'"') -PassThru
        if (!$updater.WaitForExit(120000)) { $updater.Kill(); throw 'Portable update application timed out.' }
        if ($updater.ExitCode -ne 0) { throw 'Portable update application failed.' }
        $preview=Start-Process -FilePath (Join-Path $portableRoot 'Drewski Replay Tools.exe') `
            -ArgumentList ('--preview "'+(Join-Path $work 'portable-preview')+'"') -PassThru
        if (!$preview.WaitForExit(60000)) { $preview.Kill(); throw 'Portable launcher timed out.' }
        if ($preview.ExitCode -ne 0) { throw 'The portable launcher failed.' }
        # The native launcher exits before Update.exe starts the real app.
        $deadline=[DateTime]::UtcNow.AddSeconds(60)
        do {
            $rendered=Test-Path -LiteralPath (Join-Path $work 'portable-preview\help.png')
            $running=@(Get-CimInstance Win32_Process | Where-Object { $_.ExecutablePath -eq (Join-Path $current 'Drewski Replay Tools.exe') })
            if ($rendered -and !$running.Count) { break }
            if ([DateTime]::UtcNow -ge $deadline) { throw 'The portable launcher did not finish running the updated app.' }
            Start-Sleep -Milliseconds 100
        } while ($true)
        if (!(Test-Path -LiteralPath (Join-Path $work 'portable-preview\recorder.png'))) {
            throw 'The updated app did not render its recorder page.'
        }
        foreach ($name in 'Start here.txt','docs\Third-party notices.md','Support\producer\Convert-Replay.ps1',
            'viewer\@DrewskiReplayMod\addons\dr_portable.pbo') {
            if ((Get-FileHash -LiteralPath (Join-Path $portableRoot $name)).Hash -ne
                (Get-FileHash -LiteralPath (Join-Path $payload $name)).Hash -or
                (Test-Path -LiteralPath (Join-Path $current $name))) {
                throw "The updated app must promote toolkit assets back beside the launcher: $name"
            }
        }
        & (Join-Path $framework 'csc.exe') /nologo /target:exe /platform:x64 "/reference:$current\Velopack.dll" "/out:$exe" $source
        if ($LASTEXITCODE -ne 0) { throw 'Updated portable check compilation failed.' }
        & $exe $second '1.2.4'
        if ($LASTEXITCODE -ne 0) { throw 'Updated portable check failed.' }
        Write-Output 'PASS: The real portable launcher starts the updated app and keeps updated toolkit assets at the enclosing folder root.'
    }
} finally {
    foreach ($process in (Get-CimInstance Win32_Process | Where-Object {
        $_.ExecutablePath -and $_.ExecutablePath.StartsWith($work+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)
    })) {
        Stop-Process -Id $process.ProcessId -Force -ErrorAction Stop
    }
    Remove-Item -LiteralPath $work -Recurse -Force
}
