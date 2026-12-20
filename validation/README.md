# Validation

Run commands from the source root. Use a disposable mission and destination folder for installation and conversion checks.

| Check | Command or fixture | Pass condition |
| --- | --- | --- |
| Desktop build | `.\Build.ps1` | Produces the Windows executable |
| Updater and release notes | `.\validation\Test-Updater.ps1` after building | Portable startup promotes updated toolkit assets to the enclosing folder, preserves installed paths and user files, and surfaces retryable failures; release notes track update states; config-free app sources connect to a TLS 1.2-only feed fixture using runtime defaults |
| Installer, delta and portable uploads | `.\validation\Test-ReleaseInstaller.ps1` after building | Rejects stale executables before toolkit ZIP creation, validates portable layout and migration, seeds deltas from the newest eligible earlier Windows release, uploads only current full/delta packages and feed with setup last, supports full-only first releases, and stops on download or delta failures |
| Recorder installation | `.\recorder\tests\Test-Install.ps1` | Preflight, repeat installation, local edits, backup handling and remote execution checks pass |
| Recording and conversion | `node producer/tests/smoke.cjs` on a PC with Arma 3 and Node | Selects the requested round, preserves samples and gestures, verifies the PBO, and handles invalid or duplicate destinations |
| Packaged application | `powershell.exe -STA -File validation/Desktop-Smoke.ps1 -ToolkitDirectory "<extracted app folder>" -Recording "<test RPT>"` | App buttons install, export and convert a mission, then install the replay and verify the server mod and key |
| Retail capture | `recorder/tests/RecorderSmoke.VR`; then `node recorder/tests/check-capture.cjs "<RPT>" "<decoded.aar.gz>"` | Compare expected actor state, equipment, vehicle state and writer output against the decoded log |
| Retail playback | `viewer/tests/prepare-observed-replay.cjs` and `viewer/tests/observe.sqf` | Stage a converted VR fixture in a new test mission. Inspect its RPT for completed playback checks and failures |
| In-game menus | `validation/replay-ui-probe.sqf` | Append to the client init of an isolated VR replay fixture with the actor and seat timings specified in the probe. Look for `DR_UI_DONE`, pass records and zero failure records |

Run the retail recording checks once with vanilla Arma and again with the supported server preset. Include a connected client when exercising ownership or network delivery. A local conversion test measures the producer; it cannot measure server frame time or multiplayer transfer.

Before distributing, inspect both ZIP inventories. Keep recordings, generated missions, local profiles, previous test results, repository metadata and private signing keys outside the download. Retain the component licenses and the viewer's public signature key.

After building, run `.\validation\Test-ReleaseInstaller.ps1 -WithVelopack` to also package two real releases using the pinned CLI, generate a delta with a current-only feed, and verify that the extracted portable app detects, downloads, and applies the newer release. The check launches the updated app and verifies that updated toolkit assets return to the enclosing folder root. This needs the .NET 10 SDK and restores the local `vpk` tool.

## Vehicle and recording regressions

Run `node producer/tests/smoke.cjs` on a Windows converter machine to check all channel names and phases at widths 32, 96, 97, 104, 107 and 256.

For multiplayer delivery, install the recorder into a disposable copy of `recorder/tests/VehicleDelivery.VR`. Start a private VR dedicated server with two local headless clients. Run with vanilla content and again with CBA and ACE. Keep logging enabled on all three machines. Wait for LAB_DONE in the server log and shut down the test instances before reading the logs.

```powershell
.\recorder\tests\Decode-Delivery.ps1 server.rpt decoded
node recorder/tests/check-destruction.cjs (Get-Item decoded/*.aar.gz).FullName server.rpt hc1.rpt hc2.rpt
```

The test checks four vehicles per owner, three owners, the exact destruction data sent and received, the independent server event, and the delivery counters. Audit logging belongs only in this test mission.

For private historical recordings, keep the original server log and trusted PBO JSON receipts outside the repository. Use one baseline folder per log. Supply a new destination for each test. The optional minimum width applies to every round. For an intentional format change, review differences before replacing any baseline.

```powershell
.\validation\Test-Recording.ps1 -InputLog server.rpt -Baseline previous -Destination fresh -MinimumChannels 107
```
