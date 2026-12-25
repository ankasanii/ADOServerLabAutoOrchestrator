#requires -Version 5.1
[CmdletBinding()]
param([string]$ExpectedVersion)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $PSScriptRoot 'dist\AdoServerLabAutoOrchestrator.exe'
if (-not (Test-Path -LiteralPath $exe)) { throw 'Run Build-SetupUI.ps1 first.' }
foreach ($name in @('SetupBridge.ps1', 'Build-SetupUI.ps1')) {
    $tokens = $null; $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $name), [ref]$tokens, [ref]$errors)
    if ($errors.Count) { throw ($errors.Message -join '; ') }
}
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Drawing, System.IO.Compression.FileSystem, System.Web.Extensions
$assembly = [Reflection.Assembly]::LoadFrom($exe)
$versionInfo = [Diagnostics.FileVersionInfo]::GetVersionInfo($exe)
if (-not $ExpectedVersion) { $ExpectedVersion = $versionInfo.ProductVersion }
if ($ExpectedVersion -notmatch '^\d+(?:\.\d+){3}$' -or
    $versionInfo.ProductVersion -cne $ExpectedVersion -or [version]$versionInfo.FileVersion -ne [version]$ExpectedVersion -or
    $assembly.GetName().Version -ne [version]$ExpectedVersion -or $versionInfo.ProductName -cne 'AdoServerLabAutoOrchestrator') {
    throw 'EXE product, file and assembly metadata must match the requested release version.'
}
$buildManifest = [xml](Get-Content -LiteralPath (Join-Path $PSScriptRoot 'dist\app.manifest') -Raw)
if ([version]$buildManifest.assembly.assemblyIdentity.version -ne [version]$ExpectedVersion) {
    throw 'The compiled application manifest must use the requested release version.'
}
foreach ($invalid in @('1.2.3', '1.2.3.65535', '65535.0.0.0', '1.2.3.-1', '1.2.3.4"')) {
    $rejected = $false
    try { & (Join-Path $PSScriptRoot 'Build-SetupUI.ps1') -Version $invalid }
    catch { if ($_.Exception.Message -notlike 'Build version must have four numeric components*') { throw }; $rejected = $true }
    if (-not $rejected) { throw 'Invalid build versions must fail before generating or compiling files.' }
}
$archivePath = Join-Path $PSScriptRoot 'AdoServerLabAutoOrchestrator.zip'
$checksum = (Get-Content -LiteralPath "$archivePath.sha256" -Raw).Trim()
$expectedChecksum = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant() + '  AdoServerLabAutoOrchestrator.zip'
if ($checksum -cne $expectedChecksum) { throw 'The SHA-256 sidecar must match the exact archive bytes and filename.' }
$archive = [IO.Compression.ZipFile]::OpenRead($archivePath)
try {
    $files = @($archive.Entries | Where-Object Name | ForEach-Object { $_.FullName.Replace('\', '/') })
    $expectedFiles = @('AdoServerLabAutoOrchestrator.exe', 'SetupBridge.ps1', 'README.md', 'LICENSE',
        'GuestSetup/Setup-Server.ps1', 'GuestSetup/Resume-Setup.ps1', 'GuestSetup/Setup-Releases.psm1',
        'GuestSetup/Setup-State.psm1', 'GuestSetup/Setup-Monitoring.psm1', 'GuestSetup/Monitor-Setup.ps1',
        'GuestSetup/Test-GuestSetup.ps1', 'GuestSetup/README.md')
    if ((($files | Sort-Object) -join ',') -cne (($expectedFiles | Sort-Object) -join ',')) {
        throw 'The release ZIP must contain only the required application, license, documentation and guest files.'
    }
}
finally { $archive.Dispose() }
& {
    $stream = $assembly.GetManifestResourceStream('AdoServerLabAutoOrchestrator.AppIcon.ico')
    if ($null -eq $stream) { throw 'The EXE must embed the application icon.' }
    try {
        $decoder = [Windows.Media.Imaging.IconBitmapDecoder]::new($stream,
            [Windows.Media.Imaging.BitmapCreateOptions]::PreservePixelFormat, [Windows.Media.Imaging.BitmapCacheOption]::OnLoad)
        if ((@($decoder.Frames | ForEach-Object PixelWidth | Sort-Object) -join ',') -ne '16,24,32,48,64,128,256' -or
            @($decoder.Frames | Where-Object { $_.PixelWidth -ne $_.PixelHeight }).Count) {
            throw 'The embedded icon must have square frames for common Windows/DPI sizes.'
        }
        $stream.Position = 0
        $sha = [Security.Cryptography.SHA256]::Create()
        try {
            $embeddedHash = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '')
            if ($embeddedHash -ne (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot 'Assets\AzureDevOps.ico')).Hash) {
                throw 'The embedded icon must match the authorized source asset.'
            }
        }
        finally { $sha.Dispose() }
    }
    finally { $stream.Dispose() }
    $nativeIcon = [Drawing.Icon]::ExtractAssociatedIcon($exe)
    if ($null -eq $nativeIcon) { throw 'Windows must be able to extract the EXE icon.' }
    $nativeIcon.Dispose()
}
$quote = $assembly.GetType('AdoServerLabAutoOrchestrator.SetupWindow').GetMethod('Quote')
$encode = $assembly.GetType('AdoServerLabAutoOrchestrator.SetupWindow').GetMethod('Encode')
$unsafe = "C:\Engineer O'Brien\script'; Write-Error 'unexpected.ps1"
$quoted = $quote.Invoke($null, @($unsafe))
$decoded = [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($encode.Invoke($null, @($quoted))))
if ($decoded -cne $quoted) { throw 'Command encoding must round-trip exactly.' }
$tokens = $null; $errors = $null
$ast = [Management.Automation.Language.Parser]::ParseInput($quoted, [ref]$tokens, [ref]$errors)
$strings = @($ast.FindAll({ param($node) $node -is [Management.Automation.Language.StringConstantExpressionAst] }, $true))
if ($errors.Count -or $strings.Count -ne 1 -or $strings[0].Value -cne $unsafe) { throw 'User-entered paths/options must remain a single literal, not executable commands.' }
& {
    $type = $assembly.GetType('AdoServerLabAutoOrchestrator.SetupWindow')
    $flags = [Reflection.BindingFlags]'Instance,NonPublic'
    $window = [Activator]::CreateInstance($type)
    try {
        if ($null -eq $window.Icon -or $window.Icon.Width -ne 256 -or $window.Icon.Height -ne 256) {
            throw 'The window/taskbar icon must use the embedded high-resolution application icon.'
        }
        $report = [Windows.Controls.TextBlock]::new()
        $renderer = $type.GetMethod('SetReport', [Reflection.BindingFlags]'Static,NonPublic')
        $renderer.Invoke($null, @($report, "[PASS] Good`r`n[WARN] Review`r`n[FAIL] Blocked`r`n[NOT TESTED] Delivery")) | Out-Null
        $runs = @($report.Inlines)
        $expected = @('#FF15803D', '#FF8A4B08', '#FFB91C1C', '#FF8A4B08')
        for ($index = 0; $index -lt $expected.Count; $index++) {
            $expectedColor = if ([Windows.SystemParameters]::HighContrast) { [Windows.SystemColors]::WindowTextBrush.Color.ToString() } else { $expected[$index] }
            if ($runs[$index].Foreground.Color.ToString() -ne $expectedColor) {
                throw 'Reports must distinguish passed, warning/untested and failed checks using accessible light-theme status colors.'
            }
        }
        $reportText = [Windows.Documents.TextRange]::new($report.ContentStart, $report.ContentEnd).Text
        if ($reportText -notlike '*[[]PASS] Good*[[]FAIL] Blocked*[[]NOT TESTED] Delivery*') {
            throw 'Color rendering must retain explicit status labels, not rely on color alone.'
        }
        $list = [Windows.Controls.ItemsControl]::new()
        $serializer = [System.Web.Script.Serialization.JavaScriptSerializer]::new()
        $structured = $serializer.DeserializeObject('{"Summary":"2 checks; 1 failure","Failed":1,"Checks":[{"Name":"SQL","Status":"FAIL","Detail":"Service stopped"},{"Name":"Notification","Status":"NOT TESTED","Detail":"Delivery not verified"}]}')
        $rowRenderer = $type.GetMethod('SetCheckResults', [Reflection.BindingFlags]'Static,NonPublic')
        $rowRenderer.Invoke($null, @($report, $list, $structured)) | Out-Null
        if ($list.Items.Count -ne 2 -or $list.Items[0].IsExpanded -or
            [Windows.Automation.AutomationProperties]::GetName($list.Items[0]) -ne 'SQL: FAIL' -or
            $list.Items[0].Content.Text -ne 'Service stopped' -or
            [Windows.Automation.AutomationProperties]::GetHelpText($list.Items[1]) -ne 'Delivery not verified') {
            throw 'Structured results must retain accessible status names and expandable technical details.'
        }
        $structured['Checks'][0]['Fix'] = 'Start the service.'
        $rowRenderer.Invoke($null, @($report, $list, $structured)) | Out-Null
        $visibleLines = ($list.Items[0].Header.Children[1].Children | ForEach-Object Text) -join ' | '
        if ($visibleLines -ne 'SQL | Service stopped | How to fix: Start the service.' -or $list.Items[0].Content.Text -ne 'Service stopped') {
            throw 'Failed checks must show the reason and fix without expanding.'
        }
        $list.Items[0].IsExpanded = $true
        if (-not $list.Items[0].IsExpanded) { throw 'Check details must be independently expandable.' }
        $structured['Failed'] = 0
        $rejected = $false
        try { $rowRenderer.Invoke($null, @($report, $list, $structured)) | Out-Null }
        catch { if ($_.Exception.InnerException -isnot [IO.InvalidDataException]) { throw }; $rejected = $true }
        if (-not $rejected) { throw 'Mismatched structured check counts must not display a success summary.' }
        $fit = $type.GetMethod('FitWorkArea', $flags)
        foreach ($area in @([Windows.Rect]::new(0, 0, 1280, 720), [Windows.Rect]::new(0, 0, 800, 600), [Windows.Rect]::new(0, 0, 640, 480))) {
            $fit.Invoke($window, @($area)) | Out-Null
            if ($window.Width -gt $area.Width -or $window.Height -gt $area.Height -or
                $window.MinWidth -gt $window.Width -or $window.MinHeight -gt $window.Height) {
                throw 'Initial and minimum window dimensions must fit small/high-DPI working areas.'
            }
        }
        $fit.Invoke($window, @([Windows.Rect]::new(0, 0, 1280, 1024))) | Out-Null
        $modes = $type.GetField('joinMode', $flags).GetValue($window)
        $domainControl = $type.GetField('domain', $flags).GetValue($window)
        $emailField = $type.GetField('email', $flags).GetValue($window)
        foreach ($field in @('joinMode', 'domain', 'dnsHostName', 'instance')) {
            $control = $type.GetField($field, $flags).GetValue($window)
            if ($control.Parent -ne $emailField.Parent -or [Windows.Controls.Grid]::GetColumn($control) -ne 1) {
                throw 'Environment fields must remain in the same aligned form as Email, not inside a separate expander.'
            }
        }
        if ($modes.IsEnabled -or $modes.SelectedIndex -ne -1 -or -not $domainControl.IsReadOnly) {
            throw 'Membership must remain unselected and locked before detection, and the domain field must be read-only.'
        }
        $release = New-Object 'System.Collections.Generic.Dictionary[string,object]'
        $release.Add('Supported', $true); $release.Add('Patches', @()); $release.Add('CanOverrideOs', $false)
        $release.Add('OverrideBlockedReason', 'Fixture hard restriction.')
        $type.GetField('releases', $flags).GetValue($window).Add('2022', $release)
        foreach ($name in @('metadataReady','serverAllowed','snapshotReady')) { $type.GetField($name, $flags).SetValue($window, $true) }
        $type.GetField('computerName', $flags).SetValue($window, 'labserver')
        $type.GetField('detectedDomain', $flags).SetValue($window, 'WORKGROUP')
        if ($window.Title -cne 'AdoServerLabAutoOrchestrator') { throw 'The window title must match the application name.' }
        $export = $type.GetField('export', $flags).GetValue($window)
        if ([Windows.Automation.AutomationProperties]::GetName($export) -ne 'Export diagnostics' -or -not $export.IsEnabled) { throw 'Diagnostic export must be available independently of installation eligibility.' }
        $type.GetField('exporting', $flags).SetValue($window, $true)
        $type.GetMethod('UpdateButtons', $flags).Invoke($window, @()) | Out-Null
        if ($export.IsEnabled) { throw 'A second diagnostic export must not start while one is already active.' }
        $type.GetField('exporting', $flags).SetValue($window, $false)
        $choice = [Activator]::CreateInstance($assembly.GetType('AdoServerLabAutoOrchestrator.Choice'), @('2022', 'DevOps 2022 / SQL 2022'))
        $versions = $type.GetField('version', $flags).GetValue($window)
        $versionLabel = [Windows.Automation.AutomationProperties]::GetLabeledBy($versions)
        if ($versionLabel -isnot [Windows.Controls.Label] -or $versionLabel.Target -ne $versions -or
            [Windows.Automation.AutomationProperties]::GetName($versions) -ne 'DevOps / SQL version' -or $versions.MinHeight -lt 32) {
            throw 'Form fields must have associated labels, readable automation names and usable control height.'
        }
        $versions.Items.Add($choice) | Out-Null; $versions.SelectedIndex = 0
        $type.GetMethod('UpdateMembership', $flags).Invoke($window, @()) | Out-Null
        $type.GetField('license', $flags).GetValue($window).IsChecked = $true
        $start = $type.GetField('start', $flags).GetValue($window)
        if ($modes.SelectedItem.Value -ne 'Workgroup' -or $modes.IsEnabled -or
            $domainControl.IsEnabled -or $domainControl.Text -ne '' -or -not $domainControl.IsReadOnly) {
            throw 'A standalone VM must automatically select locked Workgroup mode and disable its empty AD-domain field.'
        }
        $notesControl = $type.GetField('notes', $flags).GetValue($window)
        function Get-NoticeText {
            return ([Windows.Documents.TextRange]::new($notesControl.ContentStart, $notesControl.ContentEnd)).Text
        }
        if ((Get-NoticeText) -notlike '*Private networking is not required to install*Private/LocalSubnet only*remote access on Public networks*' -or
            (Get-NoticeText) -like '*Private network is required*') {
            throw 'Workgroup UI must explain non-blocking Public-network installation and the unchanged Private-only automatic firewall rules.'
        }
        if ((Get-NoticeText) -notlike '*WARNING - Workgroup account requirements*local administrator*not a PIN*Microsoft Entra ID/AzureAD*password-based Task Scheduler logon*' -or
            (Get-NoticeText) -like '*WARNING - Domain membership required*') {
            throw 'Workgroup mode must warn about unsupported company accounts and password-based resume before setup starts.'
        }
        $dns = $type.GetField('dnsHostName', $flags).GetValue($window)
        if (-not $start.IsEnabled -or $dns.Text -ne 'labserver' -or -not $dns.IsEnabled) { throw 'Detected Workgroup mode must use an editable VM hostname on a standalone server.' }
        $dns.Text = 'devops.lab.example.com'
        $type.GetMethod('UpdateOptions', $flags).Invoke($window, @()) | Out-Null
        if ($dns.Text -ne 'devops.lab.example.com') { throw 'Refreshing options must preserve custom DNS input.' }
        $type.GetField('joinedDomain', $flags).SetValue($window, $true)
        $type.GetMethod('UpdateButtons', $flags).Invoke($window, @()) | Out-Null
        if ($start.IsEnabled) { throw 'Workgroup mode cannot start on an AD-joined VM.' }
        $type.GetField('detectedDomain', $flags).SetValue($window, 'ak.com')
        $type.GetMethod('UpdateMembership', $flags).Invoke($window, @()) | Out-Null
        if ($modes.SelectedItem.Value -ne 'Domain' -or $modes.IsEnabled -or -not $start.IsEnabled -or
            $dns.IsEnabled -or $dns.Text -ne 'labserver.ak.com' -or
            $domainControl.Text -ne 'ak.com' -or -not $domainControl.IsReadOnly) {
            throw 'An AD-joined VM must automatically select locked Domain mode and show the detected domain/hostname without allowing edits.'
        }
        if ((Get-NoticeText) -like '*WARNING - Workgroup account requirements*' -or
            (Get-NoticeText) -like '*WARNING - Domain membership required*') {
            throw 'Account/membership warnings must clear when valid Domain mode is selected.'
        }
        $type.GetField('clientOs', $flags).SetValue($window, $true)
        $type.GetField('legacySsms', $flags).SetValue($window, $true)
        $type.GetMethod('UpdateOptions', $flags).Invoke($window, @()) | Out-Null
        $emailControl = $type.GetField('email', $flags).GetValue($window)
        if (-not $start.IsEnabled -or $emailControl.IsEnabled -or $emailControl.SelectedIndex -ne 1 -or
            (Get-NoticeText) -notlike '*SSMS 20.2.1*' -or (Get-NoticeText) -notlike '*evaluation/personal use only*') {
            throw 'Client Windows must show lab/legacy SSMS restrictions and disable unsupported Windows 10 SMTP capture.'
        }
        $release['Supported'] = $false
        $release.Add('UnsupportedReason', 'Fixture OS pairing rejected.')
        $type.GetMethod('UpdateOptions', $flags).Invoke($window, @()) | Out-Null
        if ($start.IsEnabled -or (Get-NoticeText) -notlike '*Fixture OS pairing rejected.*') { throw 'Unsupported client releases must be disabled with a visible reason.' }
        if ($type.GetField('blockers', $flags).GetValue($window).Text -notlike '*BLOCKED*Fixture hard restriction*' -or
            $type.GetField('importantNotices', $flags).GetValue($window).IsExpanded) {
            throw 'Hard prerequisite failures must remain outside collapsed warning details.'
        }
        $strictOs = $type.GetField('strictOs', $flags).GetValue($window)
        $unsupportedOs = $type.GetField('unsupportedOs', $flags).GetValue($window)
        if ($unsupportedOs.IsEnabled -or $unsupportedOs.IsChecked -or -not $strictOs.IsChecked) { throw 'Hard OS restrictions must not offer an override; strict mode is the default.' }
        $release['CanOverrideOs'] = $true
        $type.GetMethod('UpdateButtons', $flags).Invoke($window, @()) | Out-Null
        if ($start.IsEnabled -or -not $unsupportedOs.IsEnabled) { throw 'Offering an override must not enable installation without explicit acknowledgement.' }
        $type.GetMethod('UpdateNotes', $flags).Invoke($window, @()) | Out-Null
        $blockerText = $type.GetField('blockers', $flags).GetValue($window)
        if ($blockerText.Text -notlike '*not supported on this OS*Try unsupported OS*' -or
            $blockerText.ToolTip -notlike '*Fixture OS pairing rejected*' -or
            $type.GetField('blockerRow', $flags).GetValue($window).Visibility -ne 'Visible') {
            throw 'Strict OS compatibility blockers must stay visible with a short next step and retain the full reason.'
        }
        $unsupportedOs.IsChecked = $true
        if (-not $start.IsEnabled -or (Get-NoticeText) -notlike '*Installation may fail or be unsupported*') { throw 'Explicit lab override must enable eligible OS builds with visible warnings.' }
        if ($type.GetField('safetySummary', $flags).GetValue($window).Text -notlike '*Automatic reboots*No backups*Unsupported OS override*') {
            throw 'The fixed safety summary must retain reboot/no-backup warnings and an explicit unsupported OS acknowledgement.'
        }
        $headings = @($notesControl.Inlines | Where-Object {
            $_ -is [Windows.Documents.Run] -and $_.FontWeight -eq [Windows.FontWeights]::SemiBold
        })
        if ($headings.Count -lt 3 -or $headings[0].Text -ne 'WARNING - Unsupported OS override' -or
            (-not [Windows.SystemParameters]::HighContrast -and
             @($headings | ForEach-Object { $_.Foreground.ToString() } | Select-Object -Unique).Count -lt 3)) {
            throw 'Notices must have prioritized, bold, color-coded warning/caution/information headings.'
        }
        $noticesControl = $type.GetField('importantNotices', $flags).GetValue($window)
        if ($notesControl.Parent -ne $noticesControl -or $noticesControl.IsExpanded -or
            $noticesControl.Parent -isnot [Windows.Controls.Border] -or $noticesControl.Parent.Padding.Left -lt 10 -or
            $noticesControl.Header -notlike "Important notices ($($headings.Count))*") {
            throw 'Notices must appear in a padded, bordered panel rather than an unformatted text block.'
        }
        $rootPanel = $window.Content
        $optionsScroll = $type.GetField('optionsScroll', $flags).GetValue($window)
        if ($optionsScroll.VerticalScrollBarVisibility -ne 'Auto' -or
            $optionsScroll.HorizontalScrollBarVisibility -ne 'Disabled') {
            throw 'Setup options must scroll vertically and wrap to the available width.'
        }
        $extraNotice = [Windows.Documents.Run]::new(("`r`nAdditional unsupported OS and prerequisite warning for a lab installation." * 12))
        try {
            $notesControl.Inlines.Add($extraNotice)
            $noticesControl.IsExpanded = $true
            $type.GetField('detailTabs', $flags).GetValue($window).SelectedIndex = 1
            foreach ($size in @(@(848, 530), @(928, 648))) {
                $available = New-Object Windows.Size($size[0], $size[1])
                $rootPanel.Measure($available)
                $rootPanel.Arrange((New-Object Windows.Rect(0, 0, $size[0], $size[1])))
                $rootPanel.UpdateLayout()
                if ($optionsScroll.ViewportHeight -le 0 -or
                    $optionsScroll.ExtentHeight -le $optionsScroll.ViewportHeight) {
                    throw 'Long expanded notices must scroll in the options region without nested scrolling.'
                }
            }
        }
        finally { $notesControl.Inlines.Remove($extraNotice); $noticesControl.IsExpanded = $false }
        $type.GetField('domain', $flags).GetValue($window).Text = 'ak.com'
        $buildCommand = $type.GetMethod('BuildLauncherCommand', $flags)
        $command = $buildCommand.Invoke($window, @($false))
        if ($command -notlike '* -AllowUnsupportedOs *') { throw 'UI must pass an acknowledged override to the actual launcher command.' }
        $retryCommand = $buildCommand.Invoke($window, @($true))
        if ($retryCommand -notlike '* -Resume *' -or $retryCommand -like '*AllowUnsupportedOs*') { throw 'Resume command must use the saved OS acknowledgement, not supply a replacement.' }
        $strictOs.IsChecked = $true
        if ($start.IsEnabled -or $buildCommand.Invoke($window, @($false)) -like '*AllowUnsupportedOs*') { throw 'Strict mode must block unsupported OS and omit the override switch.' }
        $unsupportedOs.IsChecked = $true
        $release['CanOverrideOs'] = $false
        $type.GetMethod('UpdateButtons', $flags).Invoke($window, @()) | Out-Null
        if ($start.IsEnabled -or $unsupportedOs.IsChecked -or $unsupportedOs.IsEnabled) { throw 'Changing to a hard restriction must clear and disable a previous override.' }
        $release['CanOverrideOs'] = $true; $unsupportedOs.IsChecked = $true
        $type.GetField('hasState', $flags).SetValue($window, $true)
        $type.GetMethod('UpdateButtons', $flags).Invoke($window, @()) | Out-Null
        if ($strictOs.IsEnabled -or $unsupportedOs.IsEnabled -or $start.IsEnabled) { throw 'Saved plans must lock both OS validation choices.' }
        $type.GetField('hasState', $flags).SetValue($window, $false)
        $rcRelease = New-Object 'System.Collections.Generic.Dictionary[string,object]'
        $rcRelease.Add('Supported', $true); $rcRelease.Add('CanOverrideOs', $false); $rcRelease.Add('Patches', @())
        $type.GetField('releases', $flags).GetValue($window).Add('26H2-RC', $rcRelease)
        $versions.Items.Add([Activator]::CreateInstance($assembly.GetType('AdoServerLabAutoOrchestrator.Choice'), @('26H2-RC', 'DevOps 26H2 RC / SQL 2025'))) | Out-Null
        $versions.SelectedIndex = 1
        $patchControl = $type.GetField('patch', $flags).GetValue($window)
        if ($patchControl.IsEnabled -or $patchControl.Items.Count -ne 1 -or $patchControl.SelectedItem.Value -ne 'Skip' -or
            (Get-NoticeText) -notlike '*26H2 Release Candidate*' -or -not $start.IsEnabled) {
            throw 'RC UI must show a prerelease warning and only a disabled Skip patch choice.'
        }
        $rcCommand = $buildCommand.Invoke($window, @($false))
        if ($rcCommand -notlike "* -Version '26H2-RC'*" -or $rcCommand -notlike "* -Patch 'Skip'*") { throw 'RC launch command must preserve the separate release and Skip patch.' }
        $type.GetField('components', $flags).GetValue($window).SelectedIndex = 1
        if ($patchControl.SelectedIndex -ne 0 -or $patchControl.SelectedItem.Value -ne 'Skip') { throw 'RC SQL-only must keep its single valid patch selection.' }
        $type.GetField('components', $flags).GetValue($window).SelectedIndex = 0
        foreach ($rtw in @('2020-RTW', '2022-RTW', '2020.0.1', '2020.0.2', '2020.1', '2020.1.1', '2022.0.1')) {
            $latestNumber = switch ($rtw) { '2020.0.1' { '9' }; '2020.1' { '2' }; '2020.1.1' { '4' }; default { '1' } }
            $rtwPatch = New-Object 'System.Collections.Generic.Dictionary[string,object]'
            $rtwPatch.Add('Number', '1'); $rtwPatch.Add('Installable', $true); $rtwPatch.Add('Notes', 'RTW fixture patch')
            $rtwPatches = [Collections.Generic.List[Collections.Generic.Dictionary[string,object]]]::new()
            $rtwPatches.Add($rtwPatch)
            if ($latestNumber -ne '1') {
                $latestPatch = New-Object 'System.Collections.Generic.Dictionary[string,object]'
                $latestPatch.Add('Number', $latestNumber); $latestPatch.Add('Installable', $true)
                $latestNotes = switch ($rtw) {
                    '2020.0.1' { 'Manual task uploads and conditional Search steps NOT performed/verified.' }
                    '2020.1.1' { 'Conditional Search/Elasticsearch steps NOT performed/verified.' }
                    default { 'Update 1 fixture patch' }
                }
                $latestPatch.Add('Notes', $latestNotes)
                $rtwPatches.Add($latestPatch)
            }
            if ($rtw -eq '2020.0.2') {
                $manualPatch = New-Object 'System.Collections.Generic.Dictionary[string,object]'
                $manualPatch.Add('Number', '6'); $manualPatch.Add('Installable', $false)
                $manualPatch.Add('Notes', 'Manual task uploads; not automatically applied.')
                $rtwPatches.Add($manualPatch)
            }
            $rtwRelease = New-Object 'System.Collections.Generic.Dictionary[string,object]'
            $rtwRelease.Add('Supported', $true); $rtwRelease.Add('CanOverrideOs', $false); $rtwRelease.Add('Patches', $rtwPatches)
            $rtwRelease.Add('LatestPatchNumber', $latestNumber)
            $type.GetField('releases', $flags).GetValue($window).Add($rtw, $rtwRelease)
            $index = $versions.Items.Add([Activator]::CreateInstance($assembly.GetType('AdoServerLabAutoOrchestrator.Choice'), @($rtw, "DevOps $rtw")))
            $versions.SelectedIndex = $index
            $notice = if ($rtw -like '*-RTW') { '*Original RTW release*' }
                elseif ($rtw -in @('2020.1', '2020.1.1')) { '*Older Update 1 servicing branch*' }
                else { '*Older serviced base release*' }
            $expectedItems = if ($latestNumber -ne '1') { 4 } else { 3 }
            if (-not $patchControl.IsEnabled -or $patchControl.Items.Count -ne $expectedItems -or
                (Get-NoticeText) -notlike $notice) { throw 'Base-release UI must offer only its executable patches and show the older-release warning.' }
            if ($rtw -eq '2020.0.2' -and (Get-NoticeText) -notlike '*MANUAL STEPS REQUIRED - Patch 6*') {
                throw 'Manual-only Patch 6 must be explained without making it an automatic selection.'
            }
            $patchControl.SelectedIndex = 2
            if ($latestNumber -ne '1') {
                $patchControl.SelectedIndex = 0
                if ($rtw -in @('2020.0.1', '2020.1.1') -and (Get-NoticeText) -notlike '*Search*NOT performed/verified*') {
                    throw 'Latest must resolve to its concrete patch when showing manual-step warnings.'
                }
                $patchControl.SelectedIndex = 3
            }
            $rtwCommand = $buildCommand.Invoke($window, @($false))
            $expectedPatch = $latestNumber
            if ($rtwCommand -notlike "* -Version '$rtw'*" -or $rtwCommand -notlike "* -Patch '$expectedPatch'*") {
                throw 'RTW launcher command must preserve the separate release and selected patch.'
            }
        }
    }
    finally { $window.Close() }
}
& {
    if ($PSVersionTable.PSEdition -ne 'Desktop') {
        Write-Host 'SKIP: live polling/bridge integration requires the EXE .NET Framework runtime; run this test in Windows PowerShell 5.1.'
        return
    }
    $type = $assembly.GetType('AdoServerLabAutoOrchestrator.SetupWindow')
    $flags = [Reflection.BindingFlags]'Instance,NonPublic'
    $pollFixture = Join-Path $env:TEMP ('SetupUiPolling-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $pollFixture -Force | Out-Null
    $window = $null
    $oldContext = [Threading.SynchronizationContext]::Current
    try {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'dist\GuestSetup') -Destination $pollFixture -Recurse
        Set-Content -LiteralPath (Join-Path $pollFixture 'SetupBridge.ps1') -Value @'
param([string]$Mode, [string]$OptionsJson)
$ErrorActionPreference = 'Stop'
[IO.File]::AppendAllText((Join-Path $PSScriptRoot 'calls.txt'), "$Mode`r`n")
if ($Mode -eq 'Readiness') { $OptionsJson | Set-Content -LiteralPath (Join-Path $PSScriptRoot 'options.json') }
Get-Content -LiteralPath (Join-Path $PSScriptRoot "$Mode.json") -Raw
'@
        @{
            ServerAllowed = $true; ClientOs = $false; LegacySsms = $false; JoinedDomain = $false
            Domain = 'WORKGROUP'; ComputerName = 'labserver'; Os = 'Fixture Windows'; Account = 'labserver\labadmin'
            Releases = @(@{ Version = '2022'; SqlYear = '2022'; Supported = $true; CanOverrideOs = $false; Patches = @() })
        } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $pollFixture 'Metadata.json')
        $data = @{
            HasState = $false; Status = 'NotStarted'; Summary = 'Fixture fresh setup'; CanResume = $false
            Progress = 0; Logs = ''; Error = ''; Version = '2022'; Components = 'Both'
            JoinMode = 'Workgroup'; PatchSelection = 'Skip'; Email = 'None'; DomainName = 'WORKGROUP'
            DnsHostName = 'labserver'; AllowUnsupportedOs = $false
            Dashboard = ''; DevOpsUrl = ''; MailUrl = ''; Steps = @()
        }
        $snapshotPath = Join-Path $pollFixture 'Snapshot.json'
        $data | ConvertTo-Json | Set-Content -LiteralPath $snapshotPath
        @{ Failed = 0; Summary = 'READINESS fixture; informational only.'; Checks = @(
            @{ Name = 'HTTPS port'; Status = 'PASS'; Detail = 'alternate HTTPS 8443' }
        ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $pollFixture 'Readiness.json')
        @{ Failed = 1; Summary = 'CURRENT HEALTH fixture'; Checks = @(
            @{ Name = 'SQL service'; Status = 'FAIL'; Detail = 'SQL service stopped' },
            @{ Name = 'Actual DevOps notification'; Status = 'NOT TESTED'; Detail = 'Delivery not verified' }
        ) } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $pollFixture 'Health.json')
        [Threading.SynchronizationContext]::SetSynchronizationContext([Windows.Threading.DispatcherSynchronizationContext]::new())
        $window = [Activator]::CreateInstance($type)
        $type.GetField('folder', $flags).SetValue($window, $pollFixture)
        $pollTimer = $type.GetField('timer', $flags).GetValue($window)
        $refreshButton = $type.GetField('refresh', $flags).GetValue($window)
        $refreshNote = $type.GetField('refreshNote', $flags).GetValue($window)
        function Wait-UiCondition {
            param([scriptblock]$Condition)
            $frame = [Windows.Threading.DispatcherFrame]::new()
            $pulse = [Windows.Threading.DispatcherTimer]::new()
            $pulse.Interval = [timespan]::FromMilliseconds(25)
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $pulse.Add_Tick({
                if ((& $Condition) -or $watch.Elapsed.TotalSeconds -ge 30) { $frame.Continue = $false }
            })
            try {
                $pulse.Start()
                [Windows.Threading.Dispatcher]::PushFrame($frame)
                if (-not (& $Condition)) {
                    throw "Timed out waiting for the UI: $($type.GetField('errors', $flags).GetValue($window).Text)"
                }
            }
            finally { $pulse.Stop() }
        }
        function Invoke-ManualRefresh {
            $refreshButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            Wait-UiCondition { -not $type.GetField('refreshing', $flags).GetValue($window) }
        }
        $window.Show()
        Wait-UiCondition {
            $type.GetField('snapshotReady', $flags).GetValue($window) -and
                -not $type.GetField('refreshing', $flags).GetValue($window)
        }
        $membershipControl = $type.GetField('joinMode', $flags).GetValue($window)
        $domainControl = $type.GetField('domain', $flags).GetValue($window)
        $dnsControl = $type.GetField('dnsHostName', $flags).GetValue($window)
        $readinessButton = $type.GetField('readiness', $flags).GetValue($window)
        $healthButton = $type.GetField('health', $flags).GetValue($window)
        $tabs = $type.GetField('detailTabs', $flags).GetValue($window)
        $notices = $type.GetField('importantNotices', $flags).GetValue($window)
        if (($tabs.Items | ForEach-Object Header) -join ',' -ne 'Readiness,Progress,Results' -or $notices.IsExpanded) {
            throw 'Details must use separate tabs with notices collapsed by default.'
        }
        $window.Width = 880; $window.Height = 780
        Wait-UiCondition { [math]::Abs($window.ActualWidth - $window.Width) -lt 1 -and [math]::Abs($window.ActualHeight - $window.Height) -lt 1 }
        $window.UpdateLayout()
        $root = $window.Content
        $startButton = $type.GetField('start', $flags).GetValue($window)
        $position = $startButton.TransformToAncestor($root).Transform([Windows.Point]::new(0, 0))
        if ($position.Y -lt 0 -or $position.Y + $startButton.ActualHeight -gt $root.ActualHeight -or $startButton.ActualHeight -le 0) {
            throw 'Start must remain visible at the minimum supported window size.'
        }
        $notices.IsExpanded = $true; $window.UpdateLayout()
        $expandedPosition = $startButton.TransformToAncestor($root).Transform([Windows.Point]::new(0, 0))
        if ([math]::Abs($expandedPosition.Y - $position.Y) -gt 1) {
            throw "Expanding warning details must not move the fixed action buttons: before $position; after $expandedPosition; root $($root.ActualHeight), max $($root.MaxHeight); window $($window.ActualHeight); rows $(($root.RowDefinitions | ForEach-Object ActualHeight) -join ',')."
        }
        $ancestor = [Windows.Media.VisualTreeHelper]::GetParent($startButton)
        while ($null -ne $ancestor) {
            if ($ancestor -is [Windows.Controls.ScrollViewer]) { throw 'Action buttons must not be inside a scrollable area.' }
            $ancestor = [Windows.Media.VisualTreeHelper]::GetParent($ancestor)
        }
        $notices.IsExpanded = $false
        foreach ($size in @(@(880, 600), @(960, 720), @(880, 780))) {
            $window.Width = $size[0]; $window.Height = $size[1]
            Wait-UiCondition { [math]::Abs($window.ActualWidth - $window.Width) -lt 1 -and [math]::Abs($window.ActualHeight - $window.Height) -lt 1 }
            $window.UpdateLayout()
            $client = [Windows.Media.VisualTreeHelper]::GetParent($root)
            $point = $startButton.TransformToAncestor($client).Transform([Windows.Point]::new(0, 0))
            if ($point.Y -lt 0 -or $point.Y + $startButton.ActualHeight -gt $client.ActualHeight -or
                $root.ActualHeight -gt $client.ActualHeight -or $startButton.ActualHeight -lt 32) {
                throw "Fixed actions must fit the actual client window at $($size[0]) x $($size[1]): button $point / $($startButton.ActualHeight); client $($client.ActualHeight); root $($root.ActualHeight)."
            }
            $tabs.SelectedIndex = 1; $window.UpdateLayout()
            $logHeight = $type.GetField('logs', $flags).GetValue($window).ActualHeight
            $minimumLogHeight = if ($size[1] -ge 720) { 120 } else { 50 }
            if ($logHeight -lt $minimumLogHeight) { throw "The Progress tab must retain usable log space at $($size[0]) x $($size[1]): $logHeight" }
            $options = $type.GetField('optionsScroll', $flags).GetValue($window)
            if ($size[1] -ge 720 -and $options.ExtentHeight -gt $options.ViewportHeight + 1) {
                throw "Every setup field must be visible without scrolling at $($size[0]) x $($size[1]): $($options.ExtentHeight) > $($options.ViewportHeight)"
            }
        }
        $disabledStart = $type.GetField('start', $flags).GetValue($window)
        if (-not [Windows.SystemParameters]::HighContrast) {
            $disabledStart.IsEnabled = $false; $window.UpdateLayout()
            $presenter = $disabledStart.Template.FindName('content', $disabledStart)
            if ([Windows.Documents.TextElement]::GetForeground($presenter).Color.ToString() -ne '#FF475569') {
                throw 'Disabled primary buttons must use readable dark text, not white on grey.'
            }
            $type.GetMethod('UpdateButtons', $flags).Invoke($window, @()) | Out-Null
        }
        $tabs.SelectedIndex = 0
        $versionsControl = $type.GetField('version', $flags).GetValue($window)
        $versionsControl.IsDropDownOpen = $true; $window.UpdateLayout()
        Wait-UiCondition { $null -ne $versionsControl.ItemContainerGenerator.ContainerFromIndex(0) }
        if (-not $versionsControl.Template.FindName('PART_Popup', $versionsControl).IsOpen) { throw 'Styled dropdowns must still open their choices.' }
        $versionsControl.IsDropDownOpen = $false
        if ($startButton.Visibility -ne 'Visible' -or
            $type.GetField('resume', $flags).GetValue($window).Visibility -ne 'Collapsed') {
            throw 'Fresh setup must offer Start without an irrelevant Resume action.'
        }
        function Get-ReportText {
            param([string]$Field)
            $block = $type.GetField($Field, $flags).GetValue($window)
            $text = [Windows.Documents.TextRange]::new($block.ContentStart, $block.ContentEnd).Text
            $listName = if ($Field -eq 'dashboard') { 'healthChecks' } else { 'readinessChecks' }
            foreach ($row in $type.GetField($listName, $flags).GetValue($window).Items) {
                $text += [Windows.Automation.AutomationProperties]::GetName($row) + ' ' + $row.Content.Text
            }
            $text
        }
        if (-not $readinessButton.IsEnabled -or $healthButton.IsEnabled) { throw 'Fresh setup must enable readiness, not completed health checks.' }
        if ($type.GetField('startHint', $flags).GetValue($window).Text -notlike '*Still needed to start*license acceptance*') {
            throw 'A disabled Start must say what is still needed.'
        }
        $readinessButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        Wait-UiCondition { -not $type.GetField('checking', $flags).GetValue($window) }
        if ((Get-ReportText 'readinessReport') -notlike '*alternate HTTPS 8443*') {
            throw "The readiness button must render the bridge report: $(Get-ReportText 'readinessReport')"
        }
        if ($tabs.SelectedIndex -ne 0) { throw 'Check readiness must select the Readiness tab.' }
        if (-not $type.GetField('patch', $flags).GetValue($window).IsEnabled -or
            -not $type.GetField('email', $flags).GetValue($window).IsEnabled) {
            throw 'Patch and Email must be editable again after a readiness check.'
        }
        if ($type.GetField('readinessChecks', $flags).GetValue($window).Items.Count -ne 1) {
            throw 'Readiness must render each structured check as a row rather than a colored report paragraph.'
        }
        $sentOptions = Get-Content -LiteralPath (Join-Path $pollFixture 'options.json') -Raw | ConvertFrom-Json
        if ($sentOptions.Version -ne '2022' -or $sentOptions.JoinMode -ne 'Workgroup' -or
            $sentOptions.DnsHostName -ne 'labserver' -or $sentOptions.SqlInstance -ne 'localhost') {
            throw 'Readiness must serialize the current UI selection to the read-only bridge.'
        }
        if ($membershipControl.SelectedItem.Value -ne 'Workgroup' -or $membershipControl.IsEnabled -or
            $domainControl.IsEnabled -or $domainControl.Text -ne '' -or -not $domainControl.IsReadOnly -or
            $dnsControl.Text -ne 'labserver' -or -not $dnsControl.IsEnabled) {
            throw 'Live metadata must automatically select Workgroup on a standalone VM without asking for an AD domain.'
        }
        $dnsControl.Text = 'devops.lab.example.com'
        if ($type.GetField('readinessChecks', $flags).GetValue($window).Items.Count -ne 0) {
            throw 'Changed options must clear stale structured readiness rows.'
        }
        if ((Get-ReportText 'readinessReport') -notlike '*Options changed*') {
            throw 'Changed options must invalidate a previously displayed readiness report.'
        }
        Invoke-ManualRefresh
        if ($dnsControl.Text -ne 'devops.lab.example.com') { throw 'Refreshing a fresh setup must preserve custom Workgroup DNS input.' }
        $data.HasState = $true; $data.Status = 'Completed'; $data.Progress = 100; $data.Logs = 'FINAL_LOG_OUTPUT'
        $data.Dashboard = 'Saved setup completed; current health not checked.'
        $data.DevOpsUrl = 'https://devops.lab.example.com/tfs'; $data.MailUrl = ''
        $data.DnsHostName = 'devops.lab.example.com'
        $data | ConvertTo-Json | Set-Content -LiteralPath $snapshotPath
        Invoke-ManualRefresh
        if ($tabs.SelectedIndex -ne 2) { throw 'Completing setup must reveal the Results tab.' }
        if ($startButton.Visibility -ne 'Collapsed' -or $readinessButton.Visibility -ne 'Collapsed' -or
            $type.GetField('license', $flags).GetValue($window).Visibility -ne 'Collapsed' -or
            $type.GetField('resume', $flags).GetValue($window).Visibility -ne 'Collapsed') {
            throw 'Completed setup must not retain fresh-install or Resume actions.'
        }
        if ($readinessButton.IsEnabled -or -not $healthButton.IsEnabled -or
            -not $type.GetField('openDevOps', $flags).GetValue($window).IsEnabled -or
            $type.GetField('openMail', $flags).GetValue($window).IsEnabled) {
            throw 'Completion must lock readiness and enable only saved component links and current health checks.'
        }
        $tabs.SelectedIndex = 1
        Invoke-ManualRefresh
        if ($tabs.SelectedIndex -ne 1) { throw 'Routine refresh must preserve the user-selected tab.' }
        $healthButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        Wait-UiCondition { -not $type.GetField('checking', $flags).GetValue($window) }
        if ($tabs.SelectedIndex -ne 2) { throw 'Check health must select the Results tab.' }
        if ((Get-ReportText 'dashboard') -notlike '*SQL service: FAIL*SQL service stopped*') {
            throw 'The completion dashboard must show failed live checks rather than assuming success.'
        }
        if ($membershipControl.SelectedItem.Value -ne 'Workgroup' -or $membershipControl.IsEnabled -or
            $domainControl.Text -ne 'WORKGROUP' -or $dnsControl.Text -ne 'devops.lab.example.com' -or $dnsControl.IsEnabled) {
            throw 'A saved Workgroup plan must preserve its membership and custom hostname and lock the fields.'
        }
        $data.JoinMode = 'Domain'; $data.DomainName = 'ak.com'; $data.DnsHostName = 'labserver.ak.com'
        $data | ConvertTo-Json | Set-Content -LiteralPath $snapshotPath
        Invoke-ManualRefresh
        $type.GetMethod('UpdateMembership', $flags).Invoke($window, @()) | Out-Null
        if ($membershipControl.SelectedItem.Value -ne 'Domain' -or $membershipControl.IsEnabled -or
            $domainControl.Text -ne 'ak.com' -or $dnsControl.Text -ne 'labserver.ak.com' -or
            $type.GetField('errors', $flags).GetValue($window).Text -notlike '*Saved setup membership does not match this VM*') {
            throw 'A mismatched saved Domain plan must remain unchanged and show an explicit membership error.'
        }
        $data.JoinMode = 'Workgroup'; $data.DomainName = 'WORKGROUP'; $data.DnsHostName = 'devops.lab.example.com'
        $data | ConvertTo-Json | Set-Content -LiteralPath $snapshotPath
        Invoke-ManualRefresh
        if ($pollTimer.IsEnabled -or -not $refreshButton.IsEnabled -or
            $refreshNote.Text -notlike '*Setup completed*Automatic refresh stopped*' -or
            $type.GetField('logs', $flags).GetValue($window).Text -ne 'FINAL_LOG_OUTPUT') {
            throw 'Opening an already-completed setup must retain final logs, stop polling and keep manual Refresh enabled.'
        }
        $callsBefore = [IO.File]::ReadAllText((Join-Path $pollFixture 'calls.txt'))
        $pollTimer.Interval = [timespan]::FromMilliseconds(100)
        $quietWatch = [Diagnostics.Stopwatch]::StartNew()
        Wait-UiCondition { $quietWatch.ElapsedMilliseconds -ge 350 }
        if ([IO.File]::ReadAllText((Join-Path $pollFixture 'calls.txt')) -cne $callsBefore) {
            throw 'Completed setup must not continue making automatic bridge requests.'
        }
        $pollTimer.Interval = [timespan]::FromSeconds(10)
        $data.Status = 'Running'; $data.Progress = 40; $data.Logs = 'RUNNING_LOG_OUTPUT'
        $data | ConvertTo-Json | Set-Content -LiteralPath $snapshotPath
        Invoke-ManualRefresh
        if (-not $pollTimer.IsEnabled -or $refreshNote.Text -notlike '*Refreshes every 10 seconds*' -or
            $type.GetField('logs', $flags).GetValue($window).Text -ne 'RUNNING_LOG_OUTPUT') {
            throw 'Manual Refresh finding a non-completed state must read fresh logs and restart automatic monitoring.'
        }
        $data.Status = 'Failed'
        $data.Steps = @(@{ Name = 'SQL Server'; State = 'Done' }, @{ Name = 'Azure DevOps'; State = 'Failed' }, @{ Name = 'Final checks'; State = 'Waiting' })
        $data | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $snapshotPath
        Invoke-ManualRefresh
        $statusBlock = $type.GetField('status', $flags).GetValue($window)
        $statusText = [Windows.Documents.TextRange]::new($statusBlock.ContentStart, $statusBlock.ContentEnd).Text
        if ($type.GetField('stepList', $flags).GetValue($window).Children.Count -ne 3 -or
            $statusText -notlike '*Setup failed at step 2 of 3: Azure DevOps*Resume saved setup*') {
            throw 'A failed setup must name the failed step, list every step and say what to do next.'
        }
        $data.Status = 'Running'; $data.Steps = @()
        $data | ConvertTo-Json | Set-Content -LiteralPath $snapshotPath
        Invoke-ManualRefresh
        Set-Content -LiteralPath $snapshotPath -Value '{invalid json'
        Invoke-ManualRefresh
        if (-not $pollTimer.IsEnabled -or -not $refreshButton.IsEnabled -or
            $type.GetField('snapshotReady', $flags).GetValue($window) -or
            $type.GetField('errors', $flags).GetValue($window).Text -notlike 'Monitoring failed*') {
            throw 'Monitoring errors during active polling must remain explicit and allow automatic/manual retry.'
        }
        $data.Status = 'Failed'
        $data | ConvertTo-Json | Set-Content -LiteralPath $snapshotPath
        Invoke-ManualRefresh
        if (-not $pollTimer.IsEnabled) { throw 'A failed plan must continue polling so an external retry can be observed.' }
        $data.Status = 'Completed'; $data.Progress = 100; $data.Logs = 'FINAL_LOG_OUTPUT'
        $data | ConvertTo-Json | Set-Content -LiteralPath $snapshotPath
        Invoke-ManualRefresh
        if ($pollTimer.IsEnabled -or -not $refreshButton.IsEnabled) { throw 'Transitioning from active polling to Completed must stop the timer but not manual Refresh.' }
        @{ Report = 'DIAGNOSTIC_PREVIEW_FIXTURE' } | ConvertTo-Json |
            Set-Content -LiteralPath (Join-Path $pollFixture 'Diagnostics.json')
        $exportButton = $type.GetField('export', $flags).GetValue($window)
        $previewResult = @{ Seen = $false; Editable = $false; Versioned = $false; Disabled = $false }
        $previewPulse = [Windows.Threading.DispatcherTimer]::new()
        $previewPulse.Interval = [timespan]::FromMilliseconds(25)
        $previewPulse.Add_Tick({
            foreach ($owned in @($window.OwnedWindows)) {
                if ($owned.Title -ne 'Review diagnostics before saving') { continue }
                $previewResult.Seen = $true
                $previewResult.Disabled = -not $exportButton.IsEnabled
                $editor = @($owned.Content.Children | Where-Object { $_ -is [Windows.Controls.TextBox] })[0]
                $previewResult.Versioned = $editor.Text -like "Application version: *`r`nDIAGNOSTIC_PREVIEW_FIXTURE"
                $editor.Text = 'REVIEWED_DIAGNOSTIC_FIXTURE'
                $previewResult.Editable = -not $editor.IsReadOnly -and $editor.Text -eq 'REVIEWED_DIAGNOSTIC_FIXTURE'
                $previewPulse.Stop()
                $owned.Close()
            }
        })
        try {
            $previewPulse.Start()
            $exportButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
            Wait-UiCondition { -not $type.GetField('exporting', $flags).GetValue($window) }
            if (-not $previewResult.Seen -or -not $previewResult.Editable -or
                -not $previewResult.Versioned -or -not $previewResult.Disabled -or -not $exportButton.IsEnabled) {
                throw 'Diagnostics must open an editable, versioned preview, prevent duplicate exports, and allow cancellation.'
            }
        }
        finally { $previewPulse.Stop() }
        Set-Content -LiteralPath $snapshotPath -Value '{invalid json'
        Invoke-ManualRefresh
        if ($pollTimer.IsEnabled -or -not $refreshButton.IsEnabled -or $type.GetField('snapshotReady', $flags).GetValue($window)) {
            throw 'A failed manual check after completion must not silently restart automatic polling.'
        }
        $data.Status = 'Running'
        $data | ConvertTo-Json | Set-Content -LiteralPath $snapshotPath
        $refreshButton.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
        $window.Close()
        Wait-UiCondition { -not $type.GetField('refreshing', $flags).GetValue($window) }
        if ($pollTimer.IsEnabled) { throw 'A pending snapshot must not restart polling after the window closes.' }
    }
    finally {
        if ($null -ne $window) { $window.Close() }
        [Threading.SynchronizationContext]::SetSynchronizationContext($oldContext)
        Remove-Item -LiteralPath $pollFixture -Recurse -Force
    }
}
foreach ($name in @('Setup-Server.ps1', 'Resume-Setup.ps1', 'Setup-Releases.psm1', 'Setup-State.psm1', 'Setup-Monitoring.psm1', 'Monitor-Setup.ps1')) {
    if ((Get-FileHash -LiteralPath (Join-Path $root "GuestSetup\$name")).Hash -ne
        (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot "dist\GuestSetup\$name")).Hash) {
        throw "Bundled guest file does not match source: $name"
    }
}
& {
    foreach ($case in @(
        @{ Build = 17134; Sku = 4; Type = 1; Expected = '2020-RTW,2020.0.1,2020.0.2,2020.1,2020.1.1,2020' },
        @{ Build = 17134; Sku = 48; Type = 1; Expected = '' },
        @{ Build = 19045; Sku = 48; Type = 1; Expected = '2020-RTW,2020.0.1,2020.0.2,2020.1,2020.1.1,2020' },
        @{ Build = 26100; Sku = 48; Type = 1; Expected = '2022-RTW,2022.0.1,2022.1,2022,26H2-RC,25H2' },
        @{ Build = 26300; Sku = 4; Type = 1; Expected = '' },
        @{ Build = 26100; Sku = 101; Type = 1; Expected = '' },
        @{ Build = 26100; Sku = 7; Type = 3; Expected = '26H2-RC,25H2' },
        @{ Build = 20348; Sku = 7; Type = 2; Expected = '' }
    )) {
        function Get-CimInstance {
            [CmdletBinding()] param($ClassName)
            if ($ClassName -eq 'Win32_OperatingSystem') {
                return [pscustomobject]@{
                    ProductType = $case.Type; BuildNumber = $case.Build; OperatingSystemSKU = $case.Sku
                    OSArchitecture = '64-bit'; Caption = 'Fixture Windows'
                }
            }
            [pscustomobject]@{
                Name = 'labserver'; Domain = 'WORKGROUP'; PartOfDomain = $false
                DomainRole = $(if ($case.Type -eq 2) { 5 } else { 0 })
            }
        }
        $data = & (Join-Path $PSScriptRoot 'dist\SetupBridge.ps1') -Mode Metadata | ConvertFrom-Json
        if ($data.Releases.Count -ne 12 -or $data.Releases[-1].Version -ne '25H2' -or
            @($data.Releases | Where-Object Version -eq '26H2-RC')[0].Patches.Count) {
            throw 'Twelve UI releases must retain stable-last default selection and an empty RC patch catalog.'
        }
        $servicedZeroOne = @($data.Releases | Where-Object Version -eq '2020.0.1')[0]
        if ($servicedZeroOne.LatestPatchNumber -ne '9' -or $servicedZeroOne.Patches.Count -ne 9 -or
            @($servicedZeroOne.Patches | Where-Object { -not $_.Installable }).Count) {
            throw '2020.0.1 UI metadata must retain all nine executable patches and its own Latest default.'
        }
        foreach ($version in @('2020.1', '2020.1.1')) {
            $updateMetadata = @($data.Releases | Where-Object Version -eq $version)[0]
            $expectedCount = if ($version -eq '2020.1') { 2 } else { 4 }
            if ($updateMetadata.Patches.Count -ne $expectedCount -or
                [int]$updateMetadata.LatestPatchNumber -ne $expectedCount -or
                @($updateMetadata.Patches | Where-Object { -not $_.Installable }).Count) {
                throw 'Update 1 servicing releases must expose their own complete executable catalogs and Latest defaults.'
            }
        }
        foreach ($rtw in @('2020-RTW', '2022-RTW')) {
            $rtwMetadata = @($data.Releases | Where-Object Version -eq $rtw)[0]
            $expectedCount = if ($rtw -eq '2020-RTW') { 3 } else { 4 }
            if ($rtwMetadata.Patches.Count -ne $expectedCount -or
                @($rtwMetadata.Patches | Where-Object { -not $_.Installable }).Count) {
                throw 'UI metadata must include only the RTW-specific executable patch catalog.'
            }
            $serviced2020 = @($data.Releases | Where-Object Version -eq '2020.0.2')[0]
            $serviced2022 = @($data.Releases | Where-Object Version -eq '2022.0.1')[0]
            if ($serviced2020.Patches.Count -ne 6 -or $serviced2020.Patches[-1].Installable -or
                $serviced2020.Patches[-1].Notes -notlike '*NOT applied/verified*' -or $serviced2022.Patches.Count -ne 5) {
                throw 'Serviced-base metadata must distinguish five executable patches from manual-only 2020.0.2 Patch 6.'
            }
        }
        if ((@($data.Releases | Where-Object Supported | ForEach-Object Version) -join ',') -ne $case.Expected -or
            $data.ServerAllowed -ne ($case.Type -ne 2) -or $data.ClientOs -ne ($case.Type -eq 1) -or
            $data.LegacySsms -ne ($case.Type -eq 1 -and $case.Build -lt 22000)) {
            throw 'Bundled UI bridge must use shared client/server OS validation and expose correct client restrictions.'
        }
        foreach ($release in @($data.Releases | Where-Object { -not $_.Supported })) {
            if ([string]::IsNullOrWhiteSpace($release.UnsupportedReason)) { throw 'Every unsupported OS pairing must expose its validation error.' }
            if ($release.CanOverrideOs -ne ($case.Type -ne 2 -and $case.Sku -ne 101)) { throw 'Only OS version/build restrictions may be bypassed in UI metadata.' }
            if (-not $release.CanOverrideOs -and [string]::IsNullOrWhiteSpace($release.OverrideBlockedReason)) { throw 'Hard override restrictions must have a reason.' }
        }
    }
}
. (Join-Path $root 'GuestSetup\Resume-Setup.ps1')
Import-Module (Join-Path $root 'GuestSetup\Setup-Monitoring.psm1') -Force -ErrorAction Stop
$tokens = $null; $errors = $null
$bridge = [Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'SetupBridge.ps1'), [ref]$tokens, [ref]$errors)
foreach ($functionName in @('Invoke-UiCheck', 'Get-UiSteps', 'Get-UiCheckReport', 'Get-UiIdentity', 'Invoke-UiSql', 'Get-UiReadiness', 'Get-UiHealth',
    'Get-UiSnapshot', 'ConvertTo-UiDiagnosticText', 'Get-UiDiagnostics')) {
    $function = $bridge.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName }, $true)
    if ($null -eq $function) { throw "Missing UI bridge function: $functionName" }
    . ([scriptblock]::Create($function.Extent.Text))
}
& {
    $options = [pscustomobject]@{
        Version = '2022'; Components = 'Both'; Email = 'Capture'; Patch = 'Skip'
        JoinMode = 'Workgroup'; DomainName = ''; DnsHostName = 'labserver'
        SqlInstance = 'localhost'; AllowUnsupportedOs = $false
    }
    $fixture = @{ Free = 80GB; Admin = $true; NetworkFail = $false; PortFail = $false; SqlRunning = $false; SqlStatus = 'Stopped' }
    function Get-CimInstance {
        param($ClassName)
        if ($ClassName -eq 'Win32_ComputerSystem') { return [pscustomobject]@{ Name = 'labserver'; Domain = 'WORKGROUP'; DomainRole = 0; PartOfDomain = $false } }
        return [pscustomobject]@{ Caption = 'Fixture Windows'; ProductType = 3; BuildNumber = 20348 }
    }
    function Get-UiIdentity { [pscustomobject]@{ Name = 'labserver\labadmin'; Sid = 'S-1-5-21-1-2-3-1000'; Administrator = $fixture.Admin } }
    function Assert-SetupOperatingSystem { param($Version, $Os, [switch]$AllowUnsupportedOs, $WarningAction) }
    function Get-PSDrive { param($Name) [pscustomobject]@{ Free = $fixture.Free } }
    function Get-InstalledDevOpsTools { return ,@() }
    function Get-Service { param($Name, $ErrorAction) if ($fixture.SqlRunning) { return [pscustomobject]@{ Status = $fixture.SqlStatus } } }
    function Initialize-SetupPorts {
        param($Plan)
        if ($fixture.PortFail) { throw 'Mock no free ports.' }
        $Plan.Ports = [pscustomobject]@{ Https = 8443; Ssh = 2222; Smtp = 2525; MailUi = 5001 }
    }
    function Invoke-WebRequest {
        param($Uri, $Method, [switch]$UseBasicParsing, $TimeoutSec, $MaximumRedirection, $ErrorAction)
        if ($TimeoutSec -ne 5 -or $Method -ne 'Head') { throw 'Readiness network probes must be bounded HEAD requests.' }
        if ($fixture.NetworkFail) { throw 'Mock network unavailable.' }
        [pscustomobject]@{ StatusCode = 200; BaseResponse = [pscustomobject]@{ ResponseUri = [uri]$Uri } }
    }
    function Register-ScheduledTask { throw 'Readiness/health must never register tasks.' }
    function Save-SetupState { throw 'Readiness/health must never save state.' }
    function New-NetFirewallRule { throw 'Readiness/health must never change firewall rules.' }
    $before = $options | ConvertTo-Json
    $result = Get-UiReadiness -Options $options
    if ($result.Failed -ne 0 -or $result.Checks.Count -ne 7 -or
        $result.Report -notlike '*HTTPS 8443*' -or $result.Report -notlike '*Connectivity only*' -or
        ($options | ConvertTo-Json) -cne $before) { throw "Readiness must report actual candidate ports and limited endpoint checks without modifying the options: $($result.Report)" }
    $fixture.Free = 1GB; $fixture.Admin = $false; $fixture.NetworkFail = $true; $fixture.PortFail = $true
    $result = Get-UiReadiness -Options $options
    if ($result.Failed -ne 4 -or $result.Report -notlike '*[[]FAIL] Disk space*' -or
        @($result.Checks | Where-Object { $_.Status -eq 'FAIL' -and -not $_.Fix }).Count -or
        $result.Report -notlike '*Mock no free ports*' -or $result.Report -notlike '*Mock network unavailable*') {
        throw 'Readiness must report every failed check with a fix and continue independent checks.'
    }
    $options.Components = 'DevOpsOnly'; $fixture.Free = 80GB; $fixture.Admin = $true; $fixture.NetworkFail = $false; $fixture.PortFail = $false
    if ((Get-UiReadiness -Options $options).Report -notlike '*DevOpsOnly requires an existing*') { throw 'Readiness must reject missing SQL for DevOpsOnly.' }
    $plan = [pscustomobject]@{ Status = 'Completed'; Components = 'SqlOnly'; SqlInstance = 'localhost'; Email = 'None' }
    function Read-SetupState { param($Path) return $plan }
    function Assert-SetupPlan { param($Plan) }
    function Assert-GuestSsms { throw 'Mock SSMS missing.' }
    $fixture.SqlRunning = $true
    $result = Get-UiHealth
    if ($result.Failed -ne 2 -or $result.Report -notlike '*SQL service is Stopped*' -or $result.Report -notlike '*Mock SSMS missing*') {
        throw 'Completed state must not masquerade as healthy when current SQL or SSMS checks fail.'
    }
    $plan | Add-Member -NotePropertyName Version -NotePropertyValue '2022'
    $plan | Add-Member -NotePropertyName PatchSelection -NotePropertyValue 'Skip'
    $plan.Components = 'DevOpsOnly'; $plan.Email = 'Capture'
    function Get-SetupTfsConfig { return 'mock-devops.exe' }
    function Get-Item { param($LiteralPath, $ErrorAction) [pscustomobject]@{ VersionInfo = [pscustomobject]@{ ProductVersion = 'fixture-installed-version' } } }
    function Get-SetupDevOpsUrl { param($Plan) return 'https://labserver/tfs' }
    function Get-SetupPorts { param($Plan) [pscustomobject]@{ MailUi = 5001 } }
    function Assert-SelectedPatchCompletion { param($Plan, $Work) }
    function Invoke-RestMethod {
        param($Uri, [switch]$UseDefaultCredentials, $TimeoutSec, $ErrorAction)
        if ($TimeoutSec -ne 5) { throw 'Health HTTP requests must have a bounded timeout.' }
        if ($Uri -like '*/_apis/projects*') {
            if (-not $UseDefaultCredentials) { throw 'DevOps health must use the setup identity.' }
            return [pscustomobject]@{ count = 0; value = @() }
        }
        return [pscustomobject]@{ results = @() }
    }
    $result = Get-UiHealth
    if ($result.Failed -ne 1 -or $result.Report -notlike '*fixture-installed-version*' -or
        $result.Report -notlike '*[[]NOT TESTED] Actual DevOps notification*' -or $result.Report -notlike '*no test email sent*') {
        throw 'Health must report actual component versions and distinguish SMTP API health from notification delivery.'
    }
    $fixture.SqlStatus = 'Running'
    function Invoke-UiSql {
        param($Plan, $Query)
        if ($Query -notlike '*ProductVersion*') { throw 'Health must read the installed SQL version.' }
        $table = [Data.DataTable]::new()
        $null = $table.Columns.Add('Version', [string])
        $null = $table.Rows.Add('16.0.fixture')
        return ,$table
    }
    $result = Get-UiHealth
    if ($result.Failed -ne 0 -or $result.Report -notlike '*SQL version 16.0.fixture*' -or
        $result.Report -notlike '*[[]NOT TESTED] Actual DevOps notification*') {
        throw 'Healthy components must report measured SQL version while leaving actual notification delivery untested.'
    }
    $plan.Status = 'Failed'
    $rejected = $false
    try { Get-UiHealth | Out-Null } catch {
        if ($_.Exception.Message -notlike '*only for a completed*') { throw }
        $rejected = $true
    }
    if (-not $rejected) { throw 'Health checks must reject an incomplete plan.' }
}
& {
    $sample = @'
MSI1603: installation failed
Password="fake-test-password"
SQLSVCPASSWORD=fake-sql-password
Authorization: Bearer fake-test-bearer
{"api_key":"fake-test-key","other":"omitted"}
<Password>fake-xml-password</Password>
https://fakeuser:fakepassword@example.invalid/log?sig=fake-signature&code=fake-code
Contact fake.person@example.invalid from 192.0.2.12 and [2001:db8::12] or ::1
S-1-5-21-1-2-3-1000 C:\Users\Fake User\logs\setup.log
AK\labadmin labserver ak.com hostaaa hostbbb
'@
    $redacted = ConvertTo-UiDiagnosticText -Text $sample -SensitiveValues @('AK\labadmin', 'labserver', 'ak.com', 'hostaaa', 'hostbbb')
    foreach ($value in @('fake-test-password', 'fake-sql-password', 'fake-test-bearer', 'fake-test-key', 'fake-xml-password',
        'fakeuser', 'fakepassword', 'fake-signature', 'fake-code', 'fake.person@example.invalid', '192.0.2.12',
        '2001:db8::12', '::1', 'S-1-5-21-1-2-3-1000', 'Fake User', 'AK\labadmin', 'labserver', 'ak.com', 'hostaaa', 'hostbbb')) {
        if ($redacted.Contains($value)) { throw "Diagnostic redaction missed fixture value: $value" }
    }
    if (-not $redacted.Contains('MSI1603: installation failed')) { throw 'Diagnostic redaction must retain useful error identifiers.' }
}
$fixture = Join-Path $env:TEMP ('SetupUiTest-' + [guid]::NewGuid().ToString('N'))
$oldProgramData = $env:ProgramData
$work = Join-Path $fixture 'AdoServerLabAutoOrchestrator'
New-Item -ItemType Directory -Path $work -Force | Out-Null
$env:ProgramData = $fixture
try {
    & {
        $taskState = 'Ready'
        function Get-ScheduledTask {
            [CmdletBinding()] param()
            [pscustomobject]@{ TaskName = 'AdoServerLabAutoOrchestrator-Resume'; TaskPath = '\'; State = $taskState }
        }
        $snapshot = Get-UiSnapshot
        if ($snapshot.HasState -or $snapshot.CanResume -or $snapshot.Status -ne 'NotStarted') { throw 'No-state snapshot must not permit resume.' }
        if ((Get-UiDiagnostics).Report -notlike '*Status: NotStarted*') { throw 'Diagnostics must support a VM without saved setup.' }
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
        $plan = [pscustomobject]@{
            SchemaVersion = 4; Version = '2022'; Components = 'Both'; Email = 'Capture'
            DomainName = 'ak.com'; ComputerName = 'labserver'; SqlInstance = 'localhost'
            SetupAccount = $identity.Name; SetupSid = $identity.User.Value; StageIndex = 0
            Status = 'Failed'; LastError = 'Fixture installer failure'; CertificateThumbprint = ''
            RebootAfter = ''; PatchSelection = 'Skip'; Ports = $null
        }
        $path = Join-Path $work 'state.json'
        Save-SetupState -State $plan -Path $path
        $before = (Get-FileHash -LiteralPath $path).Hash
        $snapshot = Get-UiSnapshot
        if (-not $snapshot.HasState -or -not $snapshot.CanResume -or $snapshot.Error -ne $plan.LastError -or $snapshot.AllowUnsupportedOs) { throw 'Failed idle plan must expose error/resume and default legacy OS validation to strict.' }
        if (($snapshot.Steps | ForEach-Object State) -join ',' -notlike 'Failed,Waiting*' -or $snapshot.Steps[0].Name -ne 'SQL Server') {
            throw 'Snapshots must mark the saved stage as failed and later stages as waiting.'
        }
        & {
            function Get-SetupMonitoringLogs {
                param($Work, $Plan, $TailLines)
                return "MSI1603: fixture failure`r`nPassword=fake-diagnostic-password`r`n$($plan.SetupAccount) $($plan.SetupSid) labserver.ak.com"
            }
            $report = (Get-UiDiagnostics).Report
            if ($report -notlike '*Status: Failed*' -or $report -notlike '*MSI1603*' -or
                $report.Contains('fake-diagnostic-password') -or $report.Contains($plan.SetupAccount) -or
                $report.Contains($plan.SetupSid) -or $report.Contains('labserver.ak.com') -or
                (Get-FileHash -LiteralPath $path).Hash -ne $before) {
                throw 'Diagnostic generation must preserve state, include the selected error/log tail, and redact saved identities and credentials.'
            }
        }
        $taskState = 'Running'
        if ((Get-UiSnapshot).CanResume) { throw 'Running task cannot be resumed by the UI.' }
        $plan.StageIndex = @(Get-SetupSteps -Plan $plan).Count; $plan.Status = 'Completed'; $plan.LastError = ''
        Save-SetupState -State $plan -Path $path
        $before = (Get-FileHash -LiteralPath $path).Hash
        function Get-ScheduledTask { throw 'Completed snapshots must not require the removed resume task.' }
        $snapshot = Get-UiSnapshot
        if ($snapshot.CanResume -or $snapshot.Progress -ne 100 -or $snapshot.Status -ne 'Completed') { throw 'Completed plan must show 100% without reopening it.' }
        if (@($snapshot.Steps | Where-Object State -ne 'Done').Count) { throw 'Every step of a completed plan must show Done.' }
        if ($snapshot.DevOpsUrl -ne (Get-SetupDevOpsUrl -Plan $plan) -or $snapshot.MailUrl -ne 'http://localhost:5000' -or
            $snapshot.Dashboard -notlike '*Current service health*not been checked*' -or $snapshot.Dashboard -notlike '*NOT TESTED*') {
            throw 'Completed dashboard must expose saved component links without claiming current health or notification delivery.'
        }
        if ((Get-FileHash -LiteralPath $path).Hash -ne $before) { throw 'Monitoring must not write state.' }
        $plan.SchemaVersion = 5
        $plan | Add-Member -NotePropertyName JoinMode -NotePropertyValue 'Workgroup'
        $plan | Add-Member -NotePropertyName DnsHostName -NotePropertyValue 'devops.lab.example.com'
        $plan.DomainName = 'WORKGROUP'; $plan.SetupAccount = 'labserver\labadmin'
        Save-SetupState -State $plan -Path $path
        $before = (Get-FileHash -LiteralPath $path).Hash
        $snapshot = Get-UiSnapshot
        if ($snapshot.JoinMode -ne 'Workgroup' -or $snapshot.DnsHostName -ne 'devops.lab.example.com' -or
            $snapshot.Summary -notlike '*https://devops.lab.example.com/tfs*' -or $snapshot.CanResume) {
            throw 'Workgroup snapshot must expose the saved hostname/mode and preserve completion.'
        }
        if ((Get-FileHash -LiteralPath $path).Hash -ne $before) { throw 'Workgroup monitoring must not write state.' }
        $plan.Version = '2022.1'; $plan.PatchSelection = '4'
        $plan.StageIndex = @(Get-SetupSteps -Plan $plan).Count
        Save-SetupState -State $plan -Path $path
        $snapshot = Get-UiSnapshot
        if ($snapshot.Version -ne '2022.1' -or $snapshot.PatchSelection -ne '4') {
            throw 'UI snapshots must preserve Update 1 as a distinct release with its own saved patch.'
        }
        $plan.Version = '2020.0.1'
        foreach ($selection in @('9', 'Skip')) {
            $plan.PatchSelection = $selection
            $plan.StageIndex = @(Get-SetupSteps -Plan $plan).Count
            Save-SetupState -State $plan -Path $path
            $before = (Get-FileHash -LiteralPath $path).Hash
            $snapshot = Get-UiSnapshot
            if ($snapshot.Status -ne 'Completed' -or $snapshot.PatchSelection -ne $selection -or
                (Get-FileHash -LiteralPath $path).Hash -ne $before -or
                (($snapshot.Summary -like '*MANUAL REVIEW REQUIRED*Search/Elasticsearch*') -ne ($selection -eq '9'))) {
                throw '2020.0.1 completed snapshots must preserve the selected patch and disclose its manual task/Search steps without modifying state.'
            }
        }
        $plan.Version = '2020.1.1'
        foreach ($case in @(
            @{ Components = 'Both'; Selection = '4'; Manual = $true },
            @{ Components = 'Both'; Selection = '3'; Manual = $false },
            @{ Components = 'Both'; Selection = 'Skip'; Manual = $false },
            @{ Components = 'SqlOnly'; Selection = 'Skip'; Manual = $false }
        )) {
            $plan.Components = $case.Components; $plan.PatchSelection = $case.Selection
            if ($plan.Components -eq 'SqlOnly') { $plan.Email = 'None' }
            $plan.StageIndex = @(Get-SetupSteps -Plan $plan).Count
            Save-SetupState -State $plan -Path $path
            $before = (Get-FileHash -LiteralPath $path).Hash
            $snapshot = Get-UiSnapshot
            if ($snapshot.Status -ne 'Completed' -or $snapshot.Version -ne '2020.1.1' -or
                $snapshot.PatchSelection -ne $case.Selection -or (Get-FileHash -LiteralPath $path).Hash -ne $before -or
                (($snapshot.Summary -like '*MANUAL REVIEW REQUIRED*Search/Elasticsearch*NOT performed/verified*') -ne $case.Manual)) {
                throw '2020.1.1 completed snapshots must preserve state and retain the conditional Patch 4 Search warning only when applicable.'
            }
        }
        $plan.Components = 'Both'
        $plan.Version = '2020.0.2'; $plan.PatchSelection = '5'
        $plan.StageIndex = @(Get-SetupSteps -Plan $plan).Count
        Save-SetupState -State $plan -Path $path
        $before = (Get-FileHash -LiteralPath $path).Hash
        $snapshot = Get-UiSnapshot
        if ($snapshot.Status -ne 'Completed' -or $snapshot.PatchSelection -ne '5' -or
            $snapshot.Summary -notlike '*MANUAL STEPS REQUIRED*Patch 6*NOT applied/verified*' -or
            (Get-FileHash -LiteralPath $path).Hash -ne $before) {
            throw 'Completed setup must still show that manual Patch 6 was not applied or verified, without changing saved state.'
        }
        $plan.Version = '26H2-RC'; $plan.PatchSelection = 'Skip'
        $plan.StageIndex = @(Get-SetupSteps -Plan $plan).Count
        Save-SetupState -State $plan -Path $path
        $snapshot = Get-UiSnapshot
        if ($snapshot.Version -ne '26H2-RC' -or $snapshot.PatchSelection -ne 'Skip' -or
            $snapshot.Summary -notlike '*RELEASE CANDIDATE*' -or $snapshot.Progress -ne 100) {
            throw 'Saved RC snapshots must preserve release identity, completion and prerelease warning.'
        }
        $plan.SchemaVersion = 6
        $plan | Add-Member -NotePropertyName AllowUnsupportedOs -NotePropertyValue $true
        Save-SetupState -State $plan -Path $path
        $before = (Get-FileHash -LiteralPath $path).Hash
        $snapshot = Get-UiSnapshot
        if (-not $snapshot.AllowUnsupportedOs -or $snapshot.Summary -notlike '*LAB OVERRIDE SAVED*' -or $snapshot.CanResume) { throw 'Saved OS acknowledgement must be visible without reopening completed setup.' }
        if ((Get-FileHash -LiteralPath $path).Hash -ne $before) { throw 'Monitoring the OS acknowledgement must not write state.' }
    }
    & {
        $logFixture = Join-Path $fixture 'LogSources'
        $oldTemp = $env:TEMP; $oldSystemRoot = $env:SystemRoot; $oldProgramFiles = $env:ProgramFiles
        $fixtureProgramData = $env:ProgramData
        try {
            $env:ProgramData = Join-Path $logFixture 'ProgramData'
            $env:TEMP = Join-Path $logFixture 'UserTemp'
            $env:SystemRoot = Join-Path $logFixture 'Windows'
            $env:ProgramFiles = Join-Path $logFixture 'ProgramFiles'
            $logWork = Join-Path $env:ProgramData 'AdoServerLabAutoOrchestrator'
            $windowsTemp = Join-Path $env:SystemRoot 'Temp'
            $ssmsTemp = Join-Path $env:TEMP 'SSMS\nested'
            $productLogs = Join-Path $env:ProgramData 'Microsoft\Azure DevOps\Server Configuration\Logs'
            $sqlLogs = Join-Path $env:ProgramFiles 'Microsoft SQL Server\170\Setup Bootstrap\Log'
            $sqlRun = Join-Path $sqlLogs '20261110_172800'
            foreach ($folder in @($logWork, (Join-Path $logWork 'Logs'), $env:TEMP, $windowsTemp, $ssmsTemp, $productLogs, $sqlRun)) {
                New-Item -ItemType Directory -Path $folder -Force | Out-Null
            }
            $start = (Get-Date).AddMinutes(-5)
            $progressPath = Join-Path $logWork 'progress.log'
            $plan = [pscustomobject]@{
                SchemaVersion = 6; Version = '26H2-RC'; Components = 'Both'; Email = 'None'
                DomainName = 'WORKGROUP'; ComputerName = 'labserver'; SqlInstance = 'localhost'
                JoinMode = 'Workgroup'; DnsHostName = 'labserver'; AllowUnsupportedOs = $false
                SetupAccount = 'labserver\labadmin'; SetupSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
                StageIndex = 0; Status = 'Failed'; LastError = 'Fixture error'; CertificateThumbprint = ''
                RebootAfter = ''; PatchSelection = 'Skip'; Ports = $null
            }
            function Set-LogFixture {
                param([string]$Path, [string[]]$Lines, [datetime]$Time = (Get-Date))
                $Lines | Set-Content -LiteralPath $Path -Encoding UTF8
                (Get-Item -LiteralPath $Path).LastWriteTime = $Time
            }
            function Set-StageFixture {
                param([string]$Stage)
                $plan.StageIndex = [array]::IndexOf(@(Get-SetupSteps -Plan $plan), $Stage)
                Set-LogFixture -Path $progressPath -Lines @(
                    "$($start.AddMinutes(-20).ToString('o')) Starting $Stage",
                    'OLD_RETRY_OUTPUT',
                    "$($start.ToString('o')) Starting $Stage",
                    'CURRENT_STAGE_OUTPUT'
                )
            }
            function Get-ScheduledTask {
                [CmdletBinding()] param()
                [pscustomobject]@{ TaskName = 'AdoServerLabAutoOrchestrator-Resume'; TaskPath = '\'; State = 'Ready' }
            }
            Set-LogFixture -Path (Join-Path $env:TEMP 'azuredevops-install.log') -Lines 'DEVOPS_TEMP_OUTPUT'
            Set-LogFixture -Path (Join-Path $env:TEMP 'unrelated.log') -Lines 'UNRELATED_OUTPUT'
            Set-StageFixture -Stage 'DevOps'
            $text = Get-SetupMonitoringLogs -Work $logWork -Plan $plan
            if ($text -notlike '*DEVOPS_TEMP_OUTPUT*' -or $text -like '*OLD_RETRY_OUTPUT*' -or $text -like '*UNRELATED_OUTPUT*') {
                throw 'DevOps monitoring must select matching current TEMP logs and hide previous retries/unrelated files.'
            }
            $rootTemp = $env:TEMP
            $sessionTemp = Join-Path $rootTemp '2'
            $otherSessionTemp = Join-Path $rootTemp '3'
            $arbitraryFolder = Join-Path $rootTemp 'Unrelated'
            foreach ($folder in @($sessionTemp, $otherSessionTemp, $arbitraryFolder)) {
                New-Item -ItemType Directory -Path $folder -Force | Out-Null
            }
            $txtLog = Join-Path $rootTemp 'dd_devops_server_20261110120104.txt'
            Set-LogFixture -Path $txtLog -Lines 'DEVOPS_TXT_OUTPUT' -Time (Get-Date).AddSeconds(3)
            Set-LogFixture -Path (Join-Path $rootTemp 'dd_devops_server_old.txt') -Lines 'STALE_TXT_OUTPUT' -Time $start.AddMinutes(-1)
            Set-LogFixture -Path (Join-Path $arbitraryFolder 'dd_devops_server.txt') -Lines 'OUT_OF_SCOPE_OUTPUT' -Time (Get-Date).AddMinutes(1)
            $env:TEMP = $sessionTemp
            Save-SetupState -State $plan -Path (Join-Path $logWork 'state.json')
            $snapshot = Get-UiSnapshot
            if ($snapshot.Logs -notlike '*DEVOPS_TXT_OUTPUT*' -or $snapshot.Logs -like '*STALE_TXT_OUTPUT*' -or
                $snapshot.Logs -like '*OUT_OF_SCOPE_OUTPUT*') {
                throw 'The UI must discover screenshot-style .txt logs in the parent TEMP of an interactive numbered session without scanning arbitrary subfolders.'
            }
            Set-LogFixture -Path (Join-Path $otherSessionTemp 'dd_devops_server_component.txt') -Lines 'SESSION_TXT_OUTPUT' -Time (Get-Date).AddSeconds(5)
            $text = Get-SetupMonitoringLogs -Work $logWork -Plan $plan
            if ($text -notlike '*SESSION_TXT_OUTPUT*') { throw 'Numbered sibling TEMP session directories must be checked for installer text logs.' }
            $env:TEMP = $rootTemp
            if ((Get-SetupMonitoringLogs -Work $logWork -Plan $plan) -notlike '*SESSION_TXT_OUTPUT*') {
                throw 'A non-session TEMP root must also discover numbered session subdirectories.'
            }
            $env:TEMP = $otherSessionTemp
            $text = Get-SetupMonitoringLogs -Work $logWork -Plan $plan
            if ([regex]::Matches($text, 'SESSION_TXT_OUTPUT').Count -ne 1) { throw 'Overlapping TEMP root/session searches must not duplicate a selected file.' }
            $env:TEMP = $rootTemp
            Set-LogFixture -Path (Join-Path $windowsTemp 'dd_devops_server.txt') -Lines 'WINDOWS_TEMP_TXT_OUTPUT' -Time (Get-Date).AddSeconds(6)
            if ((Get-SetupMonitoringLogs -Work $logWork -Plan $plan) -notlike '*WINDOWS_TEMP_TXT_OUTPUT*') {
                throw 'Windows TEMP must support .txt installer logs as well as .log.'
            }
            Set-StageFixture -Stage 'Ssms'
            Set-LogFixture -Path (Join-Path $windowsTemp 'dd_ssms.log') -Lines @('SSMS_FIRST', 'SSMS_SECOND', 'SSMS_LAST')
            Set-LogFixture -Path (Join-Path $env:TEMP 'dd_vcredist.log') -Lines 'VCREDIST_OUTPUT'
            Set-LogFixture -Path (Join-Path $ssmsTemp 'detail.txt') -Lines 'SSMS_NESTED_OUTPUT'
            Set-LogFixture -Path (Join-Path $env:TEMP 'SSMS20-Setup.log') -Lines 'STALE_SETUP_OUTPUT' -Time $start.AddMinutes(-1)
            $text = Get-SetupMonitoringLogs -Work $logWork -Plan $plan -TailLines 2
            if ($text -notlike '*SSMS_SECOND*SSMS_LAST*' -or $text -notlike '*SSMS_NESTED_OUTPUT*' -or
                $text -like '*SSMS_FIRST*' -or $text -like '*DEVOPS_TEMP_OUTPUT*' -or $text -like '*VCREDIST_OUTPUT*' -or $text -like '*STALE_SETUP_OUTPUT*') {
                throw 'SSMS monitoring must include Windows TEMP and nested SSMS logs with bounded tails, stage filtering and stale-log exclusion.'
            }
            $statePathFixture = Join-Path $logWork 'state.json'
            Save-SetupState -State $plan -Path $statePathFixture
            $before = [IO.File]::ReadAllText($statePathFixture)
            $snapshot = Get-UiSnapshot
            if ($snapshot.Logs -notlike '*SSMS_NESTED_OUTPUT*' -or $snapshot.Logs -notlike '*SSMS_FIRST*' -or $snapshot.Error -ne 'Fixture error') {
                throw 'UI snapshots must include detailed current-stage installer tails and preserve saved errors.'
            }
            if ((Get-UiSnapshot).Logs -cne $snapshot.Logs -or [IO.File]::ReadAllText($statePathFixture) -cne $before) {
                throw 'Repeated UI refreshes must return the same snapshot without appending duplicates or writing state.'
            }
            $lockedLog = [IO.File]::Open((Join-Path $windowsTemp 'dd_ssms.log'), [IO.FileMode]::Open,
                [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
            try {
                $rejected = $false
                try { Get-UiSnapshot | Out-Null }
                catch [IO.IOException] { $rejected = $true }
                if (-not $rejected) { throw 'An unreadable installer log must surface an error rather than a success-shaped empty snapshot.' }
            }
            finally { $lockedLog.Dispose() }
            $console = (& (Join-Path $root 'GuestSetup\Monitor-Setup.ps1') -Once -TailLines 40 6>&1 | Out-String)
            if ($console -notlike '*SSMS_NESTED_OUTPUT*' -or $console -notlike '*SSMS_FIRST*') { throw 'Console and UI must use the same detailed log selection.' }
            Set-LogFixture -Path (Join-Path $env:TEMP 'SSMS20-Setup.log') -Lines 'LEGACY_SSMS_OUTPUT' -Time (Get-Date).AddSeconds(2)
            if ((Get-SetupMonitoringLogs -Work $logWork -Plan $plan) -notlike '*LEGACY_SSMS_OUTPUT*') { throw 'Legacy SSMS20 TEMP logs must also be selected.' }
            Set-StageFixture -Stage 'Configure'
            Set-LogFixture -Path (Join-Path $productLogs 'TFS_config.log') -Lines 'CONFIGURE_OUTPUT'
            Set-LogFixture -Path (Join-Path $logWork 'Logs\setup-fixture.log') -Lines @(
                'PREVIOUS_TRANSCRIPT_STAGE',
                "$($start.ToString('o')) Starting Configure",
                'CURRENT_TRANSCRIPT_STAGE'
            )
            $text = Get-SetupMonitoringLogs -Work $logWork -Plan $plan
            if ($text -notlike '*CONFIGURE_OUTPUT*' -or $text -notlike '*CURRENT_TRANSCRIPT_STAGE*' -or $text -like '*PREVIOUS_TRANSCRIPT_STAGE*') {
                throw 'Configuration monitoring must include product logs and trim the previous transcript stage.'
            }
            $plan.Version = '25H2'; $plan.PatchSelection = '9'
            Set-StageFixture -Stage 'Patch'
            Set-LogFixture -Path (Join-Path $productLogs 'Patch_fixture.log') -Lines 'PATCH_PRODUCT_OUTPUT'
            Set-LogFixture -Path (Join-Path $windowsTemp 'devops-patch.log') -Lines 'PATCH_TEMP_OUTPUT' -Time (Get-Date).AddSeconds(10)
            $text = Get-SetupMonitoringLogs -Work $logWork -Plan $plan
            if ($text -notlike '*PATCH_PRODUCT_OUTPUT*' -or $text -notlike '*PATCH_TEMP_OUTPUT*' -or $text -like '*CONFIGURE_OUTPUT*') {
                throw 'Patch monitoring must select current product and TEMP patch logs only.'
            }
            Set-StageFixture -Stage 'Sql'
            Set-LogFixture -Path (Join-Path $sqlLogs 'Summary.txt') -Lines 'SQL_SUMMARY_OUTPUT'
            Set-LogFixture -Path (Join-Path $sqlRun 'Detail.txt') -Lines 'SQL_DETAIL_OUTPUT'
            Set-LogFixture -Path (Join-Path $sqlRun 'component.log') -Lines 'SQL_COMPONENT_OUTPUT'
            Set-LogFixture -Path (Join-Path $env:TEMP 'SQL2025-SSEI.log') -Lines 'SQL_BOOTSTRAP_TEMP_OUTPUT'
            $text = Get-SetupMonitoringLogs -Work $logWork -Plan $plan
            foreach ($expected in @('SQL_SUMMARY_OUTPUT', 'SQL_DETAIL_OUTPUT', 'SQL_COMPONENT_OUTPUT', 'SQL_BOOTSTRAP_TEMP_OUTPUT')) {
                if ($text -notlike "*$expected*") { throw "Missing SQL monitoring source: $expected" }
            }
            $start = (Get-Date).AddHours(-1)
            Set-StageFixture -Stage 'Sql'
            $sqlSources = @(
                (Join-Path $sqlLogs 'Summary.txt'), (Join-Path $sqlRun 'Detail.txt'),
                (Join-Path $sqlRun 'component.log'), (Join-Path $env:TEMP 'SQL2025-SSEI.log')
            )
            for ($source = 0; $source -lt $sqlSources.Count; $source++) {
                Set-LogFixture -Path $sqlSources[$source] -Lines @(1..15 | ForEach-Object { "SQL_CAP_${source}_$_" }) -Time (Get-Date).AddMinutes(-9)
            }
            Add-Content -LiteralPath $progressPath -Value @(1..30 | ForEach-Object { "SCRIPT_PROGRESS_$_" })
            (Get-Item -LiteralPath $progressPath).LastWriteTime = (Get-Date).AddMinutes(-30)
            Set-LogFixture -Path (Join-Path $logWork 'Logs\setup-fixture.log') -Lines @(
                "$($start.ToString('o')) Starting Sql"
                'CURRENT_TRANSCRIPT_STAGE'
                1..30 | ForEach-Object { "SCRIPT_TRANSCRIPT_$_" }
            ) -Time (Get-Date).AddMinutes(-30)
            Save-SetupState -State $plan -Path $statePathFixture
            $snapshot = Get-UiSnapshot
            for ($source = 0; $source -lt $sqlSources.Count; $source++) {
                if ([regex]::Matches($snapshot.Logs, "(?m)^SQL_CAP_${source}_\d+\r?$").Count -ne 10 -or
                    $snapshot.Logs -notlike "*SQL_CAP_${source}_6*" -or $snapshot.Logs -notlike "*SQL_CAP_${source}_15*") {
                    throw 'UI SQL installer sources must each be capped at their last 10 lines.'
                }
            }
            if ($snapshot.Logs -notmatch 'SCRIPT_PROGRESS_1\r?\n' -or $snapshot.Logs -notmatch 'SCRIPT_TRANSCRIPT_1\r?\n' -or
                $snapshot.Logs.IndexOf('SCRIPT_TRANSCRIPT_30') -ge $snapshot.Logs.IndexOf('--- Installer details:')) {
                throw 'UI script progress/transcript must remain primary and retain 40-line tails without the installer freshness limit.'
            }
            foreach ($path in $sqlSources) { (Get-Item -LiteralPath $path).LastWriteTime = (Get-Date).AddMinutes(-11) }
            $snapshot = Get-UiSnapshot
            if ($snapshot.Logs -like '*SQL_CAP_*' -or $snapshot.Logs -notlike '*No recent installer log activity*' -or
                $snapshot.Logs -notlike '*SCRIPT_TRANSCRIPT_30*') {
                throw 'UI SQL Summary, Detail, component and TEMP logs must all respect the 10-minute freshness limit while script output remains visible.'
            }
            Set-StageFixture -Stage 'Configure'
            (Get-Item -LiteralPath (Join-Path $productLogs 'TFS_config.log')).LastWriteTime = (Get-Date).AddMinutes(-11)
            $text = Get-SetupMonitoringLogs -Work $logWork -Plan $plan
            if ($text -like '*CONFIGURE_OUTPUT*' -or $text -notlike '*No recent installer log activity*') {
                throw 'DevOps product logs must also respect the installer freshness limit.'
            }
            Set-StageFixture -Stage 'Ssms'
            foreach ($path in @((Join-Path $windowsTemp 'dd_ssms.log'), (Join-Path $ssmsTemp 'detail.txt'), (Join-Path $env:TEMP 'SSMS20-Setup.log'))) {
                (Get-Item -LiteralPath $path).LastWriteTime = (Get-Date).AddMinutes(-11)
            }
            $text = Get-SetupMonitoringLogs -Work $logWork -Plan $plan
            if ($text -like '*SSMS_NESTED_OUTPUT*' -or $text -like '*SSMS_LAST*' -or $text -like '*LEGACY_SSMS_OUTPUT*' -or
                $text -notlike '*No recent installer log activity*') {
                throw 'Nested, legacy and Windows TEMP SSMS logs must all respect the freshness limit.'
            }
            (Get-Item -LiteralPath (Join-Path $ssmsTemp 'detail.txt')).LastWriteTime = (Get-Date).AddMinutes(-9)
            $text = Get-SetupMonitoringLogs -Work $logWork -Plan $plan
            if ($text -notlike '*SSMS_NESTED_OUTPUT*' -or $text -like '*No recent installer log activity*') {
                throw 'A recent nested SSMS log must suppress the quiet-activity message even when top-level TEMP logs are old.'
            }
            $cache = Join-Path $env:ProgramData 'Package Cache'
            $core = Join-Path $cache '{BE64CD0C-C736-3B1A-A002-405B70719515}v20.0.37715\packages\DevOpsServer\Core'
            $web = Join-Path $cache '{83EFDEA7-9524-342B-96AC-545985AB4631}v20.0.37715\packages\DevOpsServer\Web'
            $otherCore = Join-Path $cache '{11111111-2222-3333-4444-555555555555}v21.1\packages\DevOpsServer\Core'
            $otherProduct = Join-Path $cache '{11111111-2222-3333-4444-555555555555}v21.1\packages\OtherProduct\Core'
            $invalidCache = Join-Path $cache 'Unrelated\packages\DevOpsServer\Core'
            foreach ($folder in @($core, $web, $otherCore, $otherProduct, $invalidCache, (Join-Path $core 'nested'))) {
                New-Item -ItemType Directory -Path $folder -Force | Out-Null
            }
            $coreCab = Join-Path $core 'core-latest.cab'
            $webMsi = Join-Path $web 'devOps_serverWeb.msi'
            Set-LogFixture -Path $coreCab -Lines 'PAYLOAD_CONTENT_MUST_NOT_BE_SHOWN' -Time (Get-Date).AddMinutes(-1)
            Set-LogFixture -Path (Join-Path $core 'core-older.cab') -Lines 'PAYLOAD_CONTENT_MUST_NOT_BE_SHOWN' -Time (Get-Date).AddMinutes(-2)
            Set-LogFixture -Path $webMsi -Lines 'PAYLOAD_CONTENT_MUST_NOT_BE_SHOWN' -Time (Get-Date).AddMinutes(-3)
            Set-LogFixture -Path (Join-Path $otherCore 'alternate-core.cab') -Lines 'PAYLOAD_CONTENT_MUST_NOT_BE_SHOWN' -Time (Get-Date).AddMinutes(-4)
            foreach ($path in @(
                (Join-Path $core 'not-a-payload.txt'), (Join-Path $core 'nested\nested.cab'),
                (Join-Path $otherProduct 'unrelated-product.cab'), (Join-Path $invalidCache 'invalid-cache.cab')
            )) { Set-LogFixture -Path $path -Lines 'PAYLOAD_CONTENT_MUST_NOT_BE_SHOWN' }
            Set-StageFixture -Stage 'DevOps'
            Save-SetupState -State $plan -Path $statePathFixture
            $stateBefore = [IO.File]::ReadAllText($statePathFixture)
            $payloadBefore = [IO.File]::ReadAllBytes($coreCab)
            $payloadTime = (Get-Item -LiteralPath $coreCab).LastWriteTime
            $lockedPayload = [IO.File]::Open($coreCab, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
            try { $snapshot = Get-UiSnapshot }
            finally { $lockedPayload.Dispose() }
            if ($snapshot.Logs -notlike '*Installer payload activity*Core:*core-latest.cab*Web:*devOps_serverWeb.msi*' -or
                $snapshot.Logs -notlike "*Size: $((Get-Item -LiteralPath $coreCab).Length) bytes; Last updated:*" -or
                $snapshot.Logs -notlike "*Last updated: $($payloadTime.ToString('yyyy-MM-dd HH:mm:ss'))*" -or
                $snapshot.Logs -match 'core-older.cab|alternate-core.cab|not-a-payload.txt|nested.cab|unrelated-product.cab|invalid-cache.cab|PAYLOAD_CONTENT_MUST_NOT_BE_SHOWN') {
                throw 'UI payload activity must show only the latest CAB/MSI metadata per Core/Web component from valid versioned caches, without reading payload contents.'
            }
            if ($snapshot.Logs.IndexOf('SCRIPT_TRANSCRIPT_30') -ge $snapshot.Logs.IndexOf('--- Installer payload activity') -or
                ($snapshot.Logs -like '*--- Installer details:*' -and
                    $snapshot.Logs.IndexOf('--- Installer payload activity') -ge $snapshot.Logs.IndexOf('--- Installer details:'))) {
                throw 'Payload metadata must appear after script output and before detailed installer logs.'
            }
            if ((Get-UiSnapshot).Logs -cne $snapshot.Logs -or [IO.File]::ReadAllText($statePathFixture) -cne $stateBefore -or
                [Convert]::ToBase64String([IO.File]::ReadAllBytes($coreCab)) -cne [Convert]::ToBase64String($payloadBefore) -or
                (Get-Item -LiteralPath $coreCab).LastWriteTime -ne $payloadTime) {
                throw 'Refreshing payload metadata must not append duplicates or modify setup state, payload bytes or modified times.'
            }
            $console = (& (Join-Path $root 'GuestSetup\Monitor-Setup.ps1') -Once -TailLines 40 6>&1 | Out-String)
            if ($console -notlike '*Installer payload activity*core-latest.cab*devOps_serverWeb.msi*') {
                throw 'The console monitor must share the same payload activity summary as the UI.'
            }
            foreach ($stage in @('Sql', 'Ssms', 'Configure', 'Verify')) {
                Set-StageFixture -Stage $stage
                if ((Get-SetupMonitoringLogs -Work $logWork -Plan $plan) -like '*Installer payload activity*') {
                    throw 'DevOps cache activity must be hidden during unrelated stages.'
                }
            }
            Set-StageFixture -Stage 'Patch'
            if ((Get-SetupMonitoringLogs -Work $logWork -Plan $plan) -notlike '*Installer payload activity*core-latest.cab*') {
                throw 'DevOps patch monitoring must also show recent matching cache payload activity.'
            }
            $start = (Get-Date).AddSeconds(-30)
            Set-StageFixture -Stage 'DevOps'
            if ((Get-SetupMonitoringLogs -Work $logWork -Plan $plan) -like '*Installer payload activity*') {
                throw 'Payload files from before the current stage/retry must not be shown.'
            }
            $start = (Get-Date).AddHours(-1)
            Set-StageFixture -Stage 'DevOps'
            foreach ($path in @($coreCab, (Join-Path $core 'core-older.cab'), $webMsi, (Join-Path $otherCore 'alternate-core.cab'))) {
                (Get-Item -LiteralPath $path).LastWriteTime = (Get-Date).AddMinutes(-11)
            }
            if ((Get-SetupMonitoringLogs -Work $logWork -Plan $plan) -like '*Installer payload activity*') {
                throw 'Payload activity older than 10 minutes must disappear even while the DevOps stage is active.'
            }
            $plan.StageIndex = [array]::IndexOf(@(Get-SetupSteps -Plan $plan), 'Verify')
            if ((Get-SetupMonitoringLogs -Work $logWork -Plan $plan) -notlike 'Waiting for the current stage*') {
                throw 'A stage with no start marker must not show stale installer output.'
            }
            $plan.StageIndex = @(Get-SetupSteps -Plan $plan).Count; $plan.Status = 'Completed'
            $text = Get-SetupMonitoringLogs -Work $logWork -Plan $plan
            if ($text -like '*SQL_COMPONENT_OUTPUT*' -or $text -notlike '*CURRENT_TRANSCRIPT_STAGE*') {
                throw 'Completed setup must retain final progress/transcript without unrelated TEMP discovery.'
            }
        }
        finally {
            $env:TEMP = $oldTemp; $env:SystemRoot = $oldSystemRoot; $env:ProgramFiles = $oldProgramFiles
            $env:ProgramData = $fixtureProgramData
            if (Test-Path -LiteralPath $logFixture) { Remove-Item -LiteralPath $logFixture -Recurse -Force }
        }
    }
}
finally {
    $env:ProgramData = $oldProgramData
    $path = Join-Path $work 'state.json'
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Force }
    Remove-Item -LiteralPath $work -Force
    Remove-Item -LiteralPath $fixture -Force
}
Write-Host 'PASS: UI command quoting/encoding, version metadata, checksum/package integrity, editable diagnostic preview/redaction, snapshots, resume gates, shared log tails and read-only monitoring.'
