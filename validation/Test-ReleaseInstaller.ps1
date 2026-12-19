[CmdletBinding()]
param([switch]$WithVelopack)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot '..\scripts\Package-ReleaseInstaller.ps1') -FunctionsOnly
$packArtifacts=${function:New-InstallerArtifacts}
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
    $fixturePages=@(@((New-TestRelease '1.2.2')))
    Invoke-ReleaseInstaller 'v1.2.3' 'fixture/repository' $work
    Assert-Uploads @($zipName)
    if (@($downloads | Where-Object { $_.EndsWith('-full.nupkg') }).Count) { throw 'ZIP-only migration must not generate new deltas.' }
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
        & $packArtifacts $payload '1.2.4' $second -RequireDelta
        $feed=Get-Content -LiteralPath (Join-Path $second 'releases.win.json') -Raw | ConvertFrom-Json
        if (@($feed.Assets).Count -ne 2 -or @($feed.Assets | Where-Object { $_.Version -ne '1.2.4' }).Count -or
            @($feed.Assets | Where-Object { $_.Type -eq 'Delta' }).Count -ne 1) { throw 'The real feed must contain only the new full and delta packages.' }
        $current=Expand-InstallerToolkit (Join-Path $first $zipName) (Join-Path $work 'real-portable') '1.2.3' -RequirePortable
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
        & $exe $second
        if ($LASTEXITCODE -ne 0) { throw 'Portable updater check failed.' }
    }
} finally { Remove-Item -LiteralPath $work -Recurse -Force }
