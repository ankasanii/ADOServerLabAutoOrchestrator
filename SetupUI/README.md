# AdoServerLabAutoOrchestrator setup UI

This is a Windows x64 WPF launcher for the existing [guest scripts](../GuestSetup/README.md).
It adds no installer logic and does not include the standalone security-maintenance
script. The supported combinations, prerequisites, patch restrictions and
reboot/resume behavior remain those of the guest scripts.

## Build and distribute

On Windows with .NET Framework 4.x developer/compiler components:

```powershell
.\SetupUI\Build-SetupUI.ps1
.\SetupUI\Test-SetupUI.ps1
```

After changing the layout, look at it as well as testing it. This saves PNG
screenshots of the main screens to `SetupUI\dist\screenshots` (ignored by Git):

```powershell
powershell.exe -NoProfile -STA -File .\SetupUI\Export-SetupUIScreenshots.ps1
```

It renders the built window off-screen without elevation or installation, using
made-up sample data. Add `-UseThisPc` to also capture this PC's real read-only
readiness results; those images include its name and account. Screenshots show
the window content without the title bar at 100% scaling, and do not include
open dropdown lists. They do not replace testing on a real VM.

For full validation, run tests in Windows PowerShell 5.1 with `-STA`, matching
the EXE's .NET Framework runtime. The live bridge/timer tests use isolated
fixtures and never run setup. PowerShell 7 runs the compatible checks but
explicitly skips that integration block because its runtime lacks the
`System.Web` dependencies used by the EXE.

The build produces `SetupUI\dist\AdoServerLabAutoOrchestrator.exe`,
`SetupUI\AdoServerLabAutoOrchestrator.zip`, and
`SetupUI\AdoServerLabAutoOrchestrator.zip.sha256`. Local builds use the UTC date
with revision `0`; pass `-Version 2026.11.13.5` to stamp a specific four-part
version. The EXE metadata and generated application manifest share that version.
CI supplies one shared version for the build, tests, and release title.
Distribute the ZIP only through channels covered by your distribution permissions.
The [GitHub Actions workflow](../.github/workflows/build-release.yml) builds and tests
the package, then attaches the ZIP and verified checksum to a GitHub release after each successful
package-affecting push to `main`; pull requests never publish. Documentation/
URL-checker-only changes run lint without building or publishing a package;
changes limited to the build workflow and that tooling set still validate the
package but do not publish a release. See the
[repository release guide](../README.md#github-actions-builds-and-releases).
Extract **the whole
ZIP** into a trusted, administrator-controlled folder on the target supported Windows VM,
then double-click `AdoServerLabAutoOrchestrator.exe`. Keep `SetupBridge.ps1` and `GuestSetup` beside
the EXE. No separate modern .NET runtime is required; it uses Windows' .NET
Framework and Windows PowerShell 5.1.

### Readiness and completion dashboard

The light Azure-style UI uses blue accents and white cards. Check results are
compact expandable rows, problems first: each has a check name and an explicit
status badge. Rows that did not pass also show a one-line reason and **How to
fix** without expanding; the full technical text is under expand. Website
connectivity is a single **Internet access** row. A busy bar shows while a check
runs, and **Start installation** lists what is still needed next to it. During
setup the **Progress** tab lists each step as done, in progress, restarting,
failed or waiting. Green passed, amber
warnings/untested, and red failed badges do not replace the text labels.
High-contrast mode keeps the default Windows control styles and colors.

The window has two columns: every setup field on the left (Version through SQL
instance and the OS check), and **Readiness**, **Progress**, and **Results** tabs
on the right. It targets 960 x 720 DIPs, with an 880 x 600 minimum reduced only
when the Windows work area is smaller. At the default size no setup field needs
scrolling; at smaller sizes the left column scrolls.

The main action buttons and short lab/reboot/no-backup safety summary stay fixed
below both columns. A blocking problem appears there as a short line with
**Show details**; the full text is under **Important notices (count)**, which is
collapsed by default. Saved/monitoring errors are displayed separately.
Readiness/health actions select their report tab; completion selects Results.
Routine refresh preserves your selected tab.

When no listed release supports the current OS, **25H2** is preselected and
marked unsupported.

Fresh setup shows **Check readiness** and **Start installation**; a saved
unfinished setup shows **Resume saved setup**, while completion hides the
fresh-install controls and license checkbox. **Refresh** lives in Progress;
**Export diagnostics** and **Help / licenses** are secondary header actions.
Fields have associated labels for keyboard/screen-reader access. Use Tab /
Shift+Tab to move between controls, Alt+K for readiness, Alt+W for blocker
details, Alt+R for refresh, Alt+E for diagnostics, and Alt+L for health.
Installation still requires the existing explicit confirmation; it is not an
Enter-key default action.

Select **Check readiness** before starting setup for a read-only report of the
selected options/account, OS, membership/DNS, disk capacity, existing
installations, and candidate TCP ports. Three bounded HTTPS HEAD probes check
Microsoft redirect/GitHub endpoint connectivity, not individual installer
availability, hashes, signatures or bootstrapper dependencies. Network failures
are reported explicitly; they do not prove a download has been removed.

Readiness does not install anything or save/reserve the proposed ports. It does
not verify your password or password-logon permission. Results are informational,
changing options invalidates the displayed report, and installation still runs
its normal prerequisite checks. The disk check recommends at least 35 GB free
on C:; allow extra space for retained downloads and projects.

After a saved setup completes, the **Completion dashboard** provides **Open Azure
DevOps**, **Open mail capture** (only for selected components), and **Check
health**. Health checks read the current SQL service/version, SSMS installation,
DevOps installed version/authenticated projects API, selected patch marker and
SMTP message API as applicable. They do not send email, repair services or
change saved setup. A patch marker is not an independent installed-file audit.
Actual DevOps notification delivery remains **NOT TESTED**. Search/manual patch
actions still require review of the release-specific setup guide. Automatic
monitoring does not run these live health checks.

### Export diagnostics

Select **Export diagnostics** to collect a local text report containing the
application version, setup summary, saved error, and selected current log tails.
An editable preview opens before the save dialog. Review it, remove anything
sensitive, then select **Save reviewed report...** and choose a local destination.
Cancel closes the preview without saving.

Redaction is best-effort, not a guarantee: review names, addresses, paths, and
credentials before sharing. The export does not upload anything, run setup, or
modify saved setup state. Raw state, full log files, and installer payloads are
not attached.

### Application icon

The EXE and window/taskbar icon embed the official Azure DevOps artwork from
[Microsoft's Azure architecture icon pack](https://learn.microsoft.com/en-us/azure/architecture/icons/).
`Assets/AzureDevOps.svg` preserves the original V25 asset
`Icons/devops/10261-icon-service-Azure-DevOps.svg`. `Assets/AzureDevOps.ico`
faithfully renders its shape and gradient with transparent 16, 24, 32, 48, 64,
128 and 256 pixel frames. The icon is embedded; no extra icon file is needed
beside the distributed EXE.

**Permission is required for this use.** Microsoft's standard architecture-icon
terms cover diagrams, training and documentation, not representing a custom
application. This icon was added following confirmation of explicit permission.
Confirm that your permission covers the intended distribution; do not assume
the standard download terms grant application-icon rights. See Microsoft's
[trademark guidelines](https://www.microsoft.com/en-us/legal/intellectualproperty/trademarks).

The executable requests administrator elevation. This build is **unsigned**;
obtain organisation-approved signing for the EXE/scripts before wider use.
SmartScreen/AppLocker/WDAC policies can block it. Do not disable organisation
security policies to run it. Like the original task workflow, the launcher uses
PowerShell's process-scoped `ExecutionPolicy Bypass`; it does not change machine
policy or bypass application-control policy.

## Use

**Account warning:** company sign-in or Microsoft Entra ID join alone does not
make the VM AD-domain joined. Use Domain mode only on an AD-domain-joined VM.
For Workgroup mode, run the UI as an organization-approved local administrator
(`VMNAME\labadmin`) with a password, not a PIN. Entra ID/AzureAD or domain accounts
on a non-AD-domain-joined VM are not supported by this workflow. Automatic
reboot/resume requires password-based Task Scheduler logon. The UI shows these
warnings before setup; the account restriction remains enforced.

**26H2 RC (preview / lab)** is a separate opt-in release using SQL 2025.
Stable `25H2` remains the default where supported. The RC shows an amber
prerelease notice and offers only a disabled "No RC patches published in this
catalog" choice, saved as `Skip`. It never uses 25H2 patches. Current selected
OS pairings match `25H2`; existing OS override and other prerequisite checks
still apply. Use a fresh disposable test deployment; this workflow does not
upgrade existing servers or provide RC-to-final upgrades. See the
[RC release notes](https://learn.microsoft.com/en-us/azure/devops/server/release-notes/azuredevopsserver26h2).

1. Create the VM yourself (domain-join it only for Domain mode), reboot, and sign in with the intended setup
   account. Review the Microsoft Developer/evaluation licenses and guest README.
2. Choose DevOps/SQL version, components, executable patch and SMTP capture/none.
   Only supported OS pairings can be started by default. SQL installs use `localhost`;
   DevOps-only can target an existing local named instance.
   The OS is detected automatically using the same validation as the CLI/worker.
   Windows 11 24H2 Pro/Enterprise/Education (non-LTSC) is offered for 2022/25H2.
   Documented Windows 10 Pro/Enterprise combinations are offered for 2020:
   Enterprise 1803, or Pro/Enterprise 1809-22H2. Client installations are for
   evaluation/personal use, not production or DevOps Proxy. Home, ARM/x86,
   unlisted newer/Insider builds are rejected by default. Domain controllers
   and unsupported editions/architectures cannot be overridden.
   Windows 10 uses archived SSMS 20.2.1 rather than SSMS 22 and disables local
   SMTP capture because its .NET 10 runtime does not cover every Windows 10
   lab version. Review Windows lifecycle/ESU and older-software security risks.
   Windows 11/Server keep SSMS 22 and optional capture. Client IIS prerequisites
   are checked before setup and enabled by the worker; a required reboot does
   not skip any installation stage.
   To deliberately try an unlisted Windows version/build, select **Try unsupported
   OS (lab only; may fail)**. The default radio button is **Require supported OS
   (recommended)**. This option is available only for OS version/build restrictions.
   The UI shows a warning and repeats it in the launch confirmation; installation
   may fail or be unsupported. Architecture, edition, domain-controller, IIS,
   SQL, account, membership, firewall and data-protection checks remain active.
   Microsoft installers may still reject the OS. Selecting the option does not
   itself start installation. The acknowledgement is saved for automatic
   reboot/resume and appears in saved status. Both radio buttons are locked
   once a plan exists; old plans default to strict validation.
   **2022 Update 1** is a separate older lab option with SQL 2022 and its own
   patches 1-4. **2022 Update 2** remains the existing `2022` option with patches
   1-12. Neither option upgrades/downgrades an existing DevOps installation.
   **Detected membership** automatically shows Domain for an AD-domain-joined VM
   or Workgroup for a non-AD-domain-joined VM. Membership cannot be changed in
   the UI. The detected AD domain is read-only and disabled/empty for a fresh
   Workgroup setup. A workgroup VM still requires a local Windows administrator
   with a password. Domain controllers remain unsupported.
   Workgroup's DNS hostname defaults to the VM name; optionally enter an existing
   custom record pointing only to this VM. DNS is not created automatically.
   HTTPS URL/certificate/binding all use the chosen name. Remote clients need
   name resolution and certificate trust. Private networking is not required
   for installation. Automatic Workgroup HTTPS/Git SSH rules remain Private /
   LocalSubnet only; remote access on Public networks requires explicitly
   approved Windows Firewall and Azure NSG rules. Setup warns when no Private
   profile exists, but continues without changing the network profile or opening
   Public access automatically.
3. Check license acceptance, click **Start installation**, and approve the warning.
4. Enter the same Windows account's password in the **masked PowerShell console**
   that opens. The UI never reads or stores the password. Review console errors.
   When it reports that the launcher has finished, close that console.
5. The UI refreshes saved status and log tails every 10 seconds until setup is
   **Completed**, then stops automatic refresh and keeps the final view visible.
   The **Refresh** button remains available, including when reopening an already
   completed setup. A manual refresh that finds a non-completed state restarts
   automatic monitoring. Failed setup and monitoring errors continue polling.
   Progress is
   **completed stages**, not byte progress or estimated install time.
   The setup/options area scrolls when warnings or status text are long; the
   log panel keeps at least 120 device-independent pixels of height, including
   at the minimum window size. Scroll the upper area to reach all controls.
   Notices have spaced, bold headings: red for override/blocking warnings,
   amber for compatibility/security cautions, and blue for prerequisites and
   information. Text labels identify severity as well as color.
6. After an automatic VM reboot, the existing scheduled task resumes setup.
   Reopen the EXE to monitor; the UI itself is not registered at startup.
7. For failure, repair the reported issue first. **Resume saved setup** preserves
   the plan/patch/ports and is available only to the original account when the
   task is idle. A completed plan cannot be overwritten.
   Saved membership, domain/workgroup name, and DNS hostname are also preserved,
   even if current membership differs; a mismatch is reported rather than
   rewriting the saved plan. Legacy plans stay Domain.

Closing the UI or monitoring window does not stop the worker. Opening a console
is **not** proof that setup started or completed; saved state/logs are authoritative.
The worker can be running while the UI is closed. No cancel/install-stop button
is provided in this first version.

2020 Patch 10 is excluded because it requires manual task ZIP uploads, not an
executable server patch. Latest/Skip/numeric choices are read from the existing
release module, not copied into the C# UI.

The UI and console monitor use the shared `GuestSetup/Setup-Monitoring.psm1`
log reader. The main view shows up to 40 lines of current-stage script progress
and worker transcript, even if they have not changed in the last 10 minutes.
Installer details follow below, with at most 10 lines per file and only files
updated within the last 10 minutes (based on file last-write time, not each
line's timestamp):

- DevOps/patch/SSMS installer logs in the current setup account's `%TEMP%`
  and `C:\Windows\Temp` (the actual Windows directory is detected), with
  `.log` or `.txt` extensions, including `dd_devops_server_*.txt`.
- Nested `%TEMP%\SSMS` logs, including `.log` and `.txt` files.
- DevOps configuration/patch product logs under ProgramData.
- SQL setup `Summary.txt`, newest timestamped run's `Detail.txt`, newest
  component log, and matching SQL/bootstrap TEMP logs.
- Current-stage progress and worker transcript during every stage; completed
  setup retains its final progress/transcript view.

For DevOps installation and patching, the reader retains the newest top-level
bundle log and up to three recent component logs, each subject to these limits.
This keeps bundle download messages visible even when a component log is newer.
Both `.log` and `.txt` bundle files are supported. CAB files are installer
payload archives, not readable logs; the monitor does not extract them.
No new output for 30 minutes by itself does not prove the installer is stalled.

During DevOps installation/patching, **Installer payload activity** appears
between the script output and installer log details when recent CAB/MSI files
exist under `%ProgramData%\Package Cache\{GUID}vVERSION\packages\DevOpsServer\Core`
or `Web`. It shows the newest file per component (across cache entries), its
full path, size in bytes and modified time. Only files updated within the last
10 minutes and since the current stage started are included. GUIDs/versions are
discovered without hardcoding; fixed-depth discovery excludes other products,
nested payload folders and reparse points. Only metadata is read: no CAB/MSI
contents are opened, extracted, modified or deleted. Recent cache writes suggest
downloading/staging, not a completion percentage or proof of a running download.
No payload section is shown when no recent matching file exists.

Each file section shows its full path and last-write time. Installer files must
also have been updated since the most recent current-stage start marker. Before that
marker exists, the monitor reports that it is waiting instead of showing old
installer output. Shared Visual Studio logs can belong to another product;
filename/time filtering is best-effort correlation, not an installer activity ID.
Numbered TEMP session directories (for example `Temp\2`) are checked one level
deep. If `%TEMP%` points at such a session directory, its parent TEMP and numbered
siblings are included. Arbitrary TEMP subfolders and other users' profiles are
not scanned (except the dedicated nested SSMS log folder). Reopen under the
setup account. If no recent installer log matches, the view reports
"No recent installer log activity (last 10 minutes). Setup may still be
downloading or working." It also lists the TEMP folders searched where applicable.
Full logs on disk are left unchanged.

Refresh replaces the displayed snapshot, not an append-only stream. Unchanged
files therefore show the same tail, not accumulating duplicates; each selected
path appears once per refresh. Progress and a transcript can describe the same
event in separate source sections. Monitoring is read-only. Missing logs are
reported where expected; access/read failures are displayed explicitly and
disable start/resume until the next successful refresh. Full product logs
remain authoritative for deeper diagnostics.
