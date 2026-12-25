#requires -Version 5.1
<#
.SYNOPSIS
Saves PNG screenshots of the setup launcher in its main states, for design review.
.DESCRIPTION
Creates the window from the compiled EXE off-screen in this process and renders it to PNG files. No elevation
is needed, nothing is installed and Start is never selected. All screens use made-up sample data by default,
so the images contain no PC or account names. Run Build-SetupUI.ps1 first.
.PARAMETER OutputPath
Folder for the PNG files. Defaults to SetupUI\dist\screenshots, which Git ignores.
.PARAMETER UseThisPc
Also capture the first screen and readiness results from this PC's real read-only checks (including the
HTTPS connectivity probes). Those two images show this PC's name and account; review them before sharing.
.EXAMPLE
powershell.exe -NoProfile -STA -File .\SetupUI\Export-SetupUIScreenshots.ps1
#>
[CmdletBinding()]
param([string]$OutputPath, [switch]$UseThisPc)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if ($PSVersionTable.PSEdition -ne 'Desktop' -or [Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') {
    throw 'Run this script with Windows PowerShell 5.1: powershell.exe -NoProfile -STA -File .\SetupUI\Export-SetupUIScreenshots.ps1'
}
$dist = Join-Path $PSScriptRoot 'dist'
$exe = Join-Path $dist 'AdoServerLabAutoOrchestrator.exe'
if (-not (Test-Path -LiteralPath $exe)) { throw 'Run Build-SetupUI.ps1 first.' }
if (-not $OutputPath) { $OutputPath = Join-Path $dist 'screenshots' }
$OutputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
New-Item -ItemType Directory -Path $OutputPath -Force | Out-Null

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
# Loading from bytes leaves the EXE unlocked for the next build.
$type = [Reflection.Assembly]::Load([IO.File]::ReadAllBytes($exe)).GetType('AdoServerLabAutoOrchestrator.SetupWindow')
$flags = [Reflection.BindingFlags]'Instance,NonPublic'
$window = $null

# These helpers read private fields, so renaming a field in SetupUI.cs means updating this script.
function Get-Field([string]$Name) {
    $field = $type.GetField($Name, $flags)
    if ($null -eq $field) { throw "SetupWindow no longer has a '$Name' field. Update this script." }
    $field.GetValue($window)
}

function Wait-Ui([scriptblock]$Condition) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    do {
        $frame = [Windows.Threading.DispatcherFrame]::new()
        $pulse = [Windows.Threading.DispatcherTimer]::new()
        $pulse.Interval = [timespan]::FromMilliseconds(100)
        $pulse.Add_Tick({ $frame.Continue = $false })
        $pulse.Start(); [Windows.Threading.Dispatcher]::PushFrame($frame); $pulse.Stop()
        if (& $Condition) { return }
    } while ($watch.Elapsed.TotalSeconds -lt 90)
    throw "The window did not become ready: $((Get-Field 'errors').Text)"
}

function Open-PreviewWindow([string]$Folder) {
    $script:window = [Activator]::CreateInstance($type)
    $type.GetField('folder', $flags).SetValue($window, $Folder)
    $window.WindowStartupLocation = 'Manual'; $window.Left = -20000; $window.Top = 0
    $window.ShowInTaskbar = $false; $window.ShowActivated = $false
    $window.Show()
    Wait-Ui { (Get-Field 'snapshotReady') -and -not (Get-Field 'refreshing') }
}

function Save-Screenshot([string]$Name) {
    Wait-Ui { $true }
    $window.UpdateLayout()
    $visual = [Windows.Media.VisualTreeHelper]::GetChild($window, 0)
    $bitmap = [Windows.Media.Imaging.RenderTargetBitmap]::new([int]$visual.ActualWidth, [int]$visual.ActualHeight, 96, 96,
        [Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($visual)
    $encoder = [Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $path = Join-Path $OutputPath "$Name.png"
    $stream = [IO.File]::Create($path)
    try { $encoder.Save($stream) } finally { $stream.Dispose() }
    Write-Host "Saved $path"
}

function Invoke-WindowButton([string]$Name) {
    (Get-Field $Name).RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Wait-Ui { -not (Get-Field 'checking') }
}

$fixture = Join-Path $env:TEMP ('SetupUiScreenshots-' + [guid]::NewGuid().ToString('N'))
function Set-Sample([string]$Name, [hashtable]$Data) {
    $Data | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $fixture "$Name.json") -Encoding UTF8
}

$oldContext = [Threading.SynchronizationContext]::Current
try {
    [Threading.SynchronizationContext]::SetSynchronizationContext([Windows.Threading.DispatcherSynchronizationContext]::new())
    New-Item -ItemType Directory -Path $fixture | Out-Null
    Copy-Item -LiteralPath (Join-Path $dist 'GuestSetup') -Destination $fixture -Recurse
    # A stand-in bridge returns the sample JSON, so no real state or checks are used.
    Set-Content -LiteralPath (Join-Path $fixture 'SetupBridge.ps1') -Value @'
param([string]$Mode, [string]$OptionsJson)
Get-Content -LiteralPath (Join-Path $PSScriptRoot "$Mode.json") -Raw
'@
    Set-Sample 'Metadata' @{
        ServerAllowed = $true; ClientOs = $false; LegacySsms = $false; JoinedDomain = $false
        Domain = 'WORKGROUP'; ComputerName = 'labserver'; Os = 'Sample: Windows Server 2025'; Account = 'labserver\labadmin'
        Releases = @(@{ Version = '25H2'; SqlYear = '2025'; Supported = $true; CanOverrideOs = $false; LatestPatchNumber = '10'
            Patches = @(@{ Number = '10'; Installable = $true; Notes = '' }) })
    }
    $sample = @{
        HasState = $false; Status = 'NotStarted'; Summary = 'No saved setup on this VM.'; CanResume = $false; Progress = 0
        Logs = ''; Error = ''; Dashboard = ''; DevOpsUrl = ''; MailUrl = ''; Steps = @()
        Version = '25H2'; Components = 'Both'; Email = 'Capture'; PatchSelection = '10'
        DomainName = 'WORKGROUP'; JoinMode = 'Workgroup'; DnsHostName = 'labserver'; AllowUnsupportedOs = $false
    }
    Set-Sample 'Snapshot' $sample
    Set-Sample 'Readiness' @{ Failed = 1; Summary = 'Read-only check; nothing was changed.'; Checks = @(
        @{ Name = 'Account and options'; Status = 'PASS'; Detail = 'Sample result.' },
        @{ Name = 'Disk space'; Status = 'FAIL'; Detail = 'Sample: only 20 GB free on C:.'; Fix = 'Free at least 35 GB on drive C:.' },
        @{ Name = 'Internet access'; Status = 'PASS'; Detail = 'Sample result.' }) }
    Set-Sample 'Health' @{ Failed = 1; Summary = 'Read-only check. A completed setup is not a guarantee of current health.'; Checks = @(
        @{ Name = 'SQL Server'; Status = 'PASS'; Detail = 'Sample result.' },
        @{ Name = 'Mail capture'; Status = 'FAIL'; Detail = 'Sample: not responding.'; Fix = 'Start the mail capture task, then check again.' },
        @{ Name = 'Actual DevOps notification'; Status = 'NOT TESTED'; Detail = 'Sample: not verified.' }) }

    Open-PreviewWindow $fixture
    Save-Screenshot '1-fresh'
    Invoke-WindowButton 'readiness'
    Save-Screenshot '2-readiness'
    (Get-Field 'detailTabs').SelectedIndex = 1
    Save-Screenshot '3-progress-not-started'
    (Get-Field 'detailTabs').SelectedIndex = 0
    (Get-Field 'importantNotices').IsExpanded = $true
    Save-Screenshot '4-notices'
    (Get-Field 'importantNotices').IsExpanded = $false
    $window.Width = $window.MinWidth; $window.Height = $window.MinHeight
    Wait-Ui { [math]::Abs($window.ActualWidth - $window.Width) -lt 1 -and [math]::Abs($window.ActualHeight - $window.Height) -lt 1 }
    Save-Screenshot '5-smallest-size'
    $window.Close()

    $names = 'SQL Server', 'Azure DevOps', 'Mail capture', 'Configure DevOps', 'Patch 10', 'SSMS', 'Final checks'
    $sample.HasState = $true; $sample.Summary = '25H2 / Both / Capture / Workgroup'
    $sample.Logs = "Sample: SQL Server installed`r`nSample: Azure DevOps installer started"
    foreach ($case in @(
        @{ Shot = '6-installing'; Status = 'Running'; Current = 'In progress'; Error = ''; Resume = $false },
        @{ Shot = '7-failed'; Status = 'Failed'; Current = 'Failed'; Error = 'Sample: installer returned exit code 1603.'; Resume = $true })) {
        $sample.Status = $case.Status; $sample.Error = $case.Error; $sample.CanResume = $case.Resume; $sample.Progress = 14
        $sample.Steps = @(for ($index = 0; $index -lt $names.Count; $index++) {
            @{ Name = $names[$index]; State = $(if ($index -eq 0) { 'Done' } elseif ($index -eq 1) { $case.Current } else { 'Waiting' }) }
        })
        Set-Sample 'Snapshot' $sample
        Open-PreviewWindow $fixture
        Save-Screenshot $case.Shot
        $window.Close()
    }

    $sample.Status = 'Completed'; $sample.Error = ''; $sample.CanResume = $false; $sample.Progress = 100
    $sample.Steps = @($names | ForEach-Object { @{ Name = $_; State = 'Done' } })
    $sample.Dashboard = "Saved setup completed.`r`nSelect Check health to inspect current services.`r`nActual DevOps notification: NOT TESTED."
    $sample.DevOpsUrl = 'https://labserver/tfs'; $sample.MailUrl = 'http://localhost:5000'
    Set-Sample 'Snapshot' $sample
    Open-PreviewWindow $fixture
    Save-Screenshot '8-completed'
    Invoke-WindowButton 'health'
    Save-Screenshot '9-health'
    $window.Close()

    if ($UseThisPc) {
        Open-PreviewWindow $dist
        Save-Screenshot 'this-pc-1-first-screen'
        if ((Get-Field 'readiness').IsEnabled) {
            Invoke-WindowButton 'readiness'
            Save-Screenshot 'this-pc-2-readiness'
        }
        else { Write-Warning 'Readiness is unavailable because this PC has a saved setup.' }
        $window.Close()
        Write-Warning 'The this-pc images show this PC name and account. Review them before sharing.'
    }
}
finally {
    if ($null -ne $window) { $window.Close() }
    [Threading.SynchronizationContext]::SetSynchronizationContext($oldContext)
    if (Test-Path -LiteralPath $fixture) { Remove-Item -LiteralPath $fixture -Recurse -Force }
}
