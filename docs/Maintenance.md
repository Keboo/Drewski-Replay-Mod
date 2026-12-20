# Maintenance map

## From mission to replay

```text
Desktop app  app/ReplayTools.cs
  Mission recorder
    recorder/Install-Recorder.ps1    check and install capture scripts
    scripts/mission-files.cjs       package the editable mission for hosting
  Replay converter
    producer/Convert-Replay.ps1     select input, rounds and output
      producer/rpt/                 decode RPT records and build checkpoints
      producer/export.cjs           assemble one mission per round
        producer/bake/              build animation corrections
        producer/runtime/           supply the replay mission and its menus
        producer/portable/          encode, verify and write the PBO
  Viewer setup
    scripts/mission-files.cjs       install a finished replay
    scripts/Install-Viewer.ps1      verify and install the shared server addon
```

## Where to make a change

| Change | Start here | Check afterwards |
| --- | --- | --- |
| Desktop menus or help | `app/ReplayTools.cs` and `app/Theme.xaml` | Desktop workflow, including from an extracted ZIP |
| Mission installation or remote execution | `recorder/Install-Recorder.ps1` and `recorder/MissionConfig.ps1` | Installer, reinstall and backup tests |
| Recorded entity fields | `recorder/payload/bellum/replay-capture.sqf`, `local.sqf` and `vehicle-capture.sqf` | Capture on the owning machine and decode the resulting RPT |
| Server acceptance and output | `BAR_fnc_receive` and `BAR_fnc_emit` in `recorder/payload/bellum/init.sqf`, plus `delivery.sqf` and `wire.sqf` | Converter round trip, packet gaps and round boundaries |
| Conversion or file size | `producer/export.cjs`, `producer/rpt/ReplayConverter.cs` and `producer/portable/lib/direct.cjs` | Decoded pages, schedules, receipt and size check |
| Playback and scrubbing | `producer/runtime/replay/bootstrap.sqf`, `player.sqf` and `seek-state.sqf` | Forward and backward seeks, repeated requests and actor restoration |
| In-game menus | `navigation.sqf` for the roster and guide, `hud.sqf` for the timeline, `lighting.sqf` and `portrait-ui.sqf` for lighting | In-game replay UI probe |
| Camera input | `producer/runtime/replay/camera.sqf` and `manual-camera.sqf` | Follow, mounts, deliberate release and key guide |
| Shared addon | `viewer/addon-source/` and `viewer/build-viewer.cjs` | Rebuild, compare addon contents and verify server installation |

The in-game menus are embedded in each exported mission. Convert a new replay to exercise a template change. Existing PBOs keep their embedded scripts. Legacy 3.6.5 conversions have a separate compatibility path in `direct.cjs`.

## Build on Windows

1. Run `.\Build.ps1` in Windows PowerShell to compile the WPF executable with the .NET Framework compiler.
2. Use `.\scripts\Prepare-Runtime.ps1 -NodeArchive <upstream-zip>` to stage the pinned Windows x64 Node runtime. Supply `-LegacyArchiveReader <reader-exe>` to include the supported BRL reader. The script validates the input digests.
3. To build the viewer payload, run `node viewer/build-viewer.cjs "<Arma 3 installation>" "<new output folder>"`. For a signed distribution, stage matching signed PBOs and their public key under `viewer/@DrewskiReplayMod`. The server installer checks `scripts/viewer-hashes.json` against that directory. Keep private keys outside the checkout.
4. Run the [validation checks](../validation/README.md). Create a Windows ZIP with `.\scripts\Package-Windows.ps1 -DestinationZip <new-zip-outside-checkout>`. The packager rejects executables without portable toolkit layout support before creating the ZIP and verifies every archived file against its staged source. If it rejects an older executable, rerun `.\Build.ps1` before packaging.

The staging ZIP places the executable and start guide in `Drewski Replay Tools`. **viewer** contains the launcher mod, **docs** contains user instructions and notices, and **Support** holds the producer, recorder, scripts and Node runtime. The source tree keeps these components at the root for editing. Release packaging replaces this staging ZIP with a Velopack portable ZIP using the same download filename, keeping these toolkit assets beside the launcher rather than nesting them in `current`.

NuGet resolves and downloads packages; this build script handles compiler references and deployment. When changing packages, update its explicit DLL paths and the required-file lists in both packaging scripts. Use compatible .NET Framework assets without MSBuild targets or binding redirects; the selected Velopack/Newtonsoft.Json assets require neither.

The executable embeds its .NET Framework 4.7.2 target metadata so HTTPS uses the operating system's modern TLS defaults, including on redirects to GitHub release assets. No `.exe.config` is needed; rebuilding removes a leftover config from older builds.

### Build a ZIP without Arma

Use an existing toolkit release ZIP to stage the signed viewer and pinned runtime/native binaries, then rebuild the app and package current source. From the checkout in Windows PowerShell:

```powershell
.\scripts\Prepare-ReleaseAssets.ps1 -ReferenceZip "$env:USERPROFILE\Downloads\Drewski-Replay-Tools-Windows-x64.zip"
.\Build.ps1
.\scripts\Package-Windows.ps1 -DestinationZip "$env:USERPROFILE\Downloads\Drewski-release-new\Drewski-Replay-Tools-Windows-x64.zip"
```

Choose a fresh output path outside the checkout. The helper accepts staging ZIPs and both portable layouts (toolkit assets beside the launcher or inside `current`). It checks the viewer against `scripts/viewer-hashes.json` and the Node executable/license, BRL reader and compression binaries against pinned SHA-256 hashes. Missing, duplicate, changed or conflicting assets fail without replacing existing files. It never copies the old app, scripts or documentation over current source.

This reuses the signed viewer, not a rebuild of addon-source changes. Those changes still require an Arma-based viewer build with matching signatures and an updated hash manifest. Upload the new staging ZIP to the release; the installer workflow below generates the versioned installer and updater-enabled portable ZIP.

## Installer releases and updates

The **Package Windows installer** action consumes the existing `Drewski-Replay-Tools-Windows-x64.zip` asset; it does not rebuild the app. Upload a complete ZIP built with Velopack startup support before publishing the release. Old ZIPs cannot acquire update support merely by being repackaged.

Publishing a release triggers packaging automatically. GitHub does not trigger release actions when a draft is created. For a draft, select **Actions -> Package Windows installer -> Run workflow** and enter its tag. The workflow must be available on the default branch for manual dispatch and at the relevant ref for release events. If the ZIP was uploaded after publication, run the workflow manually.

The version comes from the actual release tag, accepting SemVer such as `1.2.3`, `v1.2.3`, or `v1.2.3-beta.1`. Invalid tags fail. The action extracts the ZIP and uploads `Drewski-Replay-Tools-Setup.exe`, the full update package, a delta update package when a compatible earlier release exists, and `releases.win.json` to that same release. It also replaces `Drewski-Replay-Tools-Windows-x64.zip` with Velopack's portable output, retaining the `Drewski Replay Tools` enclosing folder. The legacy `RELEASES` file generated by Velopack is not uploaded. It does not create or publish a release or change its draft/prerelease status. The app checks published stable releases only.

Delta generation uses Velopack's `BestSpeed` mode. For new installer releases, the script downloads the newest lower-version published `DrewskiReplayTools` full package with a Windows feed into the packaging output directory first. Stable releases exclude prerelease bases; prereleases may use earlier published prereleases. Drafts, the current version, and newer versions are never used. With no eligible base (including the first installer release), packaging is full-only. A failed base download or a missing expected delta fails the workflow. Only the new version's packages appear in its uploaded feed; the downloaded base is not uploaded again.

Extract the release ZIP into a writable location and open `Drewski Replay Tools.exe` in the enclosing folder. **Support**, **viewer**, **docs**, `Start here.txt`, the license, and the dependency DLLs are beside this launcher. Velopack still needs `current` for the real executable, its dependency DLLs, and `sq.version`; only these internal runtime files are nested. Keep `Update.exe`, `.portable`, and `current` intact. They let Velopack recognize the portable installation and use the same update checks and download/restart actions as the installed app, without running setup.

Portable startup resolves toolkit paths from the enclosing folder. After an update replaces `current`, startup moves the newly installed toolkit folders and guides back to the enclosing folder and refreshes its DLL copies. It overwrites distributed files but preserves unrelated user files; a failed move prevents startup and retains the source file for retry. Installed copies keep their existing layout. Build the app from these sources before uploading a staging ZIP: packaging rejects earlier executables that only know how to find toolkit assets inside `current`.

The workflow installs the .NET 10 SDK. `global.json` selects the latest installed .NET 10 feature band, and `.config/dotnet-tools.json` pins `vpk` to 1.2.161. The packaging script uses `dotnet tool restore` to restore its NuGet packages, then `dotnet tool run vpk` to create the installer. The SDK is required only for release packaging; `Build.ps1` keeps its existing NuGet installation and direct .NET Framework compilation.

Rerunning on a release with an existing setup and an old staging or nested portable ZIP upgrades only the ZIP, preserving the installer, full package, and feed without adding deltas. A complete release with a validated root-layout portable ZIP makes reruns a no-op. To regenerate an existing release with deltas, review and remove its generated setup, update packages and feed first; retain the toolkit ZIP. Installer staging reassembles the root toolkit assets and `current` runtime in scratch space, never packaging the portable launcher as the app. The portable ZIP is replaced after the update artifacts, and a new setup is uploaded last so it marks successful completion. Conflicting partial update uploads fail without overwriting assets; review and remove incomplete installer artifacts before retrying. Keep the full and delta `.nupkg` and `releases.win.json` assets together: neither setup nor the portable ZIP alone can provide updates.

`app/AppUpdates.cs` owns the startup/hourly checks and the explicit download/restart actions. Auto-apply on startup is disabled in `Main`; ordinary exit does not schedule an apply. Restart is blocked during active toolkit jobs. The package ID stays `DrewskiReplayTools`.

For fork testing, the app and README currently point to `Keboo/Drewski-Replay-Mod`. Before submitting the upstream PR, change the app's `RepositoryUrl` and README download URLs to `businessdrewski-hash/Drewski-Replay-Mod`. The workflow always uses its own repository for asset operations.

No signing certificates are configured. Test installers are unsigned and may produce Windows trust warnings; production code signing requires separately supplied credentials.
