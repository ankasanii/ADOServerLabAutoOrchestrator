#requires -Version 5.1
[CmdletBinding()]
param([ValidateSet('Metadata', 'Snapshot', 'Diagnostics', 'Readiness', 'Health')][string]$Mode,
    [string]$OptionsJson)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
[Console]::OutputEncoding = New-Object Text.UTF8Encoding($false)
$guest = Join-Path $PSScriptRoot 'GuestSetup'
. (Join-Path $guest 'Resume-Setup.ps1')
Import-Module (Join-Path $guest 'Setup-Monitoring.psm1') -Force -ErrorAction Stop

function Invoke-UiCheck {
    param([string]$Name, [scriptblock]$Check, [string]$Fix)
    try {
        $detail = & $Check
        [pscustomobject]@{ Name = $Name; Status = 'PASS'; Detail = [string]($detail -join '; '); Fix = '' }
    }
    catch {
        [pscustomobject]@{ Name = $Name; Status = 'FAIL'; Detail = $_.Exception.Message; Fix = $Fix }
    }
}

function Get-UiSteps {
    param([psobject]$Plan)
    $names = @{ Sql = 'SQL Server'; DevOps = 'Azure DevOps'; Smtp = 'Mail capture'; Configure = 'Configure DevOps'
        Patch = "Patch $($Plan.PatchSelection)"; Ssms = 'SSMS'; Verify = 'Final checks' }
    $steps = @(Get-SetupSteps -Plan $Plan)
    for ($index = 0; $index -lt $steps.Count; $index++) {
        $state = if ($index -lt $Plan.StageIndex) { 'Done' }
        elseif ($index -gt $Plan.StageIndex) { 'Waiting' }
        else {
            switch ($Plan.Status) { 'Failed' { 'Failed' } 'RebootPending' { 'Restarting' } 'Running' { 'In progress' } default { 'Waiting' } }
        }
        [pscustomobject]@{ Name = $names[$steps[$index]]; State = $state }
    }
}

function Get-UiCheckReport {
    param([object[]]$Checks, [string]$Notice)
    $failed = @($Checks | Where-Object Status -eq 'FAIL').Count
    [pscustomobject]@{
        Failed = $failed
        Summary = $Notice
        Checks = @($Checks)
        Report = (@($Notice, "Checks: $($Checks.Count); failures: $failed") +
            @($Checks | ForEach-Object { "[$($_.Status)] $($_.Name): $($_.Detail)" })) -join "`r`n"
    }
}

function Get-UiIdentity {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    [pscustomobject]@{
        Name = $identity.Name; Sid = $identity.User.Value
        Administrator = ([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole(
            [Security.Principal.WindowsBuiltInRole]::Administrator)
    }
}

function Invoke-UiSql {
    param([psobject]$Plan, [string]$Query)
    $builder = [Data.SqlClient.SqlConnectionStringBuilder]::new()
    $builder['Data Source'] = $Plan.SqlInstance; $builder['Initial Catalog'] = 'master'
    $builder['Integrated Security'] = $true; $builder['Encrypt'] = $true
    $builder['TrustServerCertificate'] = $true; $builder['Connect Timeout'] = 5
    $connection = [Data.SqlClient.SqlConnection]::new($builder.ConnectionString)
    try {
        $connection.Open()
        $command = $connection.CreateCommand(); $command.CommandTimeout = 5
        $command.CommandText = $Query
        $table = [Data.DataTable]::new()
        $reader = $command.ExecuteReader()
        try { $table.Load($reader) } finally { $reader.Dispose() }
        return ,$table
    }
    finally { $connection.Dispose() }
}

function Get-UiReadiness {
    param([psobject]$Options)
    $computer = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
    $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop
    $identity = Get-UiIdentity
    $plan = [pscustomobject]@{
        SchemaVersion = 6; Version = $Options.Version; Components = $Options.Components
        Email = $Options.Email; PatchSelection = (Resolve-SetupPatchChoice -Version $Options.Version -Choice $Options.Patch); JoinMode = $Options.JoinMode
        DomainName = $(if ($Options.JoinMode -eq 'Workgroup') { $computer.Domain } else { $Options.DomainName })
        DnsHostName = $Options.DnsHostName; SqlInstance = $Options.SqlInstance
        ComputerName = $computer.Name; SetupAccount = $identity.Name; SetupSid = $identity.Sid
        AllowUnsupportedOs = $Options.AllowUnsupportedOs; Ports = $null
        StageIndex = 0; Status = 'Pending'; LastError = ''; CertificateThumbprint = ''; RebootAfter = ''
    }
    $checks = @(
        Invoke-UiCheck 'Account and options' -Fix 'Use an administrator account. In Workgroup mode it must be a local account (PC-NAME\user) with a password; company sign-in accounts only work on AD-domain-joined PCs.' {
            Assert-SetupPlan -Plan $plan
            if (-not $identity.Administrator) { throw 'Run the UI elevated as the intended setup administrator.' }
            'Valid plan; elevated administrator. Password/logon permission is not verified by this check.'
        }
        Invoke-UiCheck 'Windows version' -Fix "Choose another version or use a supported lab VM. For testing only, select 'Try unsupported OS' if it is available." {
            Assert-SetupOperatingSystem -Version $plan.Version -Os $os -AllowUnsupportedOs:$plan.AllowUnsupportedOs -WarningAction SilentlyContinue
            Assert-SetupClientOptions -Plan $plan -Os $os
            if ($plan.AllowUnsupportedOs) { "LAB OVERRIDE selected; unsupported OS may fail: $($os.Caption)" }
            else { $os.Caption }
        }
        Invoke-UiCheck 'Domain and DNS' -Fix 'Make sure the DNS hostname points to this PC. In Domain mode, also check the connection to the domain.' {
            Assert-SetupMachineIdentity -Plan $plan -Computer $computer
            if ($plan.JoinMode -eq 'Domain' -and -not (Test-ComputerSecureChannel -ErrorAction Stop)) { throw 'Domain secure channel is unhealthy.' }
            if ($plan.Components -ne 'SqlOnly') { Assert-SetupHostResolution -Plan $plan }
            "$($plan.JoinMode); hostname $($plan.DnsHostName). Domain DNS beyond secure-channel validation is not tested."
        }
        Invoke-UiCheck 'Disk space' -Fix 'Free at least 35 GB on drive C:.' {
            $disk = Get-PSDrive -Name C -ErrorAction Stop
            if ($disk.Free -lt 35GB) { throw 'At least 35 GB free on C: is required for this readiness recommendation.' }
            "$([math]::Round($disk.Free / 1GB, 1)) GB free on C:; allow extra space for SSMS, retained downloads and projects."
        }
        Invoke-UiCheck 'Existing software' -Fix 'Use a fresh VM, or choose the Components option that matches what is already installed.' {
            if ($plan.Components -ne 'SqlOnly' -and (Get-InstalledDevOpsTools).Count -gt 0) { throw 'DevOps is already installed; fresh setup is not an upgrade.' }
            if ($plan.Components -ne 'DevOpsOnly' -and $plan.SqlInstance -ne 'localhost') { throw 'Fresh SQL setup requires the default localhost instance.' }
            $service = Get-Service -Name (Get-SqlServiceName -Instance $plan.SqlInstance) -ErrorAction SilentlyContinue
            if ($service) {
                if ($service.Status -ne 'Running') { throw 'Existing SQL service is not running.' }
                $details = Invoke-UiSql -Plan $plan -Query @'
SELECT CONVERT(int, SERVERPROPERTY('ProductMajorVersion')) AS Major,
       CONVERT(int, SERVERPROPERTY('IsFullTextInstalled')) AS FullText,
       CONVERT(nvarchar(128), SERVERPROPERTY('Edition')) AS Edition,
       CONVERT(nvarchar(128), SERVERPROPERTY('Collation')) AS Collation,
       IS_SRVROLEMEMBER('sysadmin') AS SysAdmin
'@
                Assert-SqlDetails -Details $details -Release (Get-SetupRelease -Version $plan.Version)
                'Existing SQL meets setup requirements.'
            }
            elseif ($plan.Components -eq 'DevOpsOnly') { throw 'DevOpsOnly requires an existing running supported SQL instance.' }
            else { 'Fresh SQL installation planned.' }
        }
        Invoke-UiCheck 'Network ports' -Fix 'Stop the program using the port, or free one of the alternate ports, then check again.' {
            Initialize-SetupPorts -Plan $plan 3>$null
            $ports = Get-SetupPorts -Plan $plan
            "Candidates available now: HTTPS $($ports.Https), SSH $($ports.Ssh), SMTP $($ports.Smtp), web $($ports.MailUi). Only selected components are probed; ports are not saved or reserved."
        }
        Invoke-UiCheck 'Internet access' -Fix 'Check the network, proxy or firewall, then check again.' {
            $failures = @(foreach ($url in @('https://go.microsoft.com', 'https://aka.ms', 'https://github.com')) {
                try {
                    $response = Invoke-WebRequest -Uri $url -Method Head -UseBasicParsing -TimeoutSec 5 -MaximumRedirection 10 -ErrorAction Stop
                    if ($response.BaseResponse.ResponseUri.Scheme -ne 'https') { throw 'Redirected away from HTTPS.' }
                }
                catch { "$url - $($_.Exception.Message)" }
            })
            if ($failures.Count) { throw ($failures -join '; ') }
            'go.microsoft.com, aka.ms and github.com responded over HTTPS. Connectivity only; individual installer downloads are not verified.'
        }
    )
    Get-UiCheckReport -Checks $checks -Notice 'Read-only check; nothing was changed. Installation checks prerequisites again.'
}

function Get-UiHealth {
    $work = Join-Path $env:ProgramData 'AdoServerLabAutoOrchestrator'
    $plan = Read-SetupState -Path (Join-Path $work 'state.json')
    Assert-SetupPlan -Plan $plan
    if ($plan.Status -ne 'Completed') { throw 'Current health checks are available only for a completed saved setup.' }
    $checks = @(Invoke-UiCheck 'SQL Server' -Fix 'Start the SQL Server service, then check again.' {
        $service = Get-Service -Name (Get-SqlServiceName -Instance $plan.SqlInstance) -ErrorAction Stop
        if ($service.Status -ne 'Running') { throw "SQL service is $($service.Status)." }
        $details = Invoke-UiSql -Plan $plan -Query "SELECT CONVERT(nvarchar(128), SERVERPROPERTY('ProductVersion')) AS Version"
        if ($details.Rows.Count -ne 1) { throw 'SQL version query returned an invalid result.' }
        "Running; SQL version $($details.Rows[0].Version)."
    })
    if ($plan.Components -ne 'DevOpsOnly') {
        $checks += Invoke-UiCheck 'SSMS' -Fix 'Repair or reinstall SQL Server Management Studio.' { Assert-GuestSsms; 'Expected SSMS installation detected.' }
    }
    if ($plan.Components -ne 'SqlOnly') {
        $checks += Invoke-UiCheck 'Azure DevOps' -Fix 'Check that IIS and the Azure DevOps services are running, and that you are signed in with the setup account.' {
            $tool = Get-SetupTfsConfig
            $version = (Get-Item -LiteralPath $tool -ErrorAction Stop).VersionInfo.ProductVersion
            $api = (Get-SetupRelease -Version $plan.Version).ApiVersion
            $projects = Invoke-RestMethod -Uri "$(Get-SetupDevOpsUrl -Plan $plan)/DefaultCollection/_apis/projects?api-version=$api" -UseDefaultCredentials -TimeoutSec 5 -ErrorAction Stop
            if ($null -eq $projects.PSObject.Properties['count'] -or $null -eq $projects.PSObject.Properties['value']) { throw 'Projects API response is invalid.' }
            "Installed version $version; authenticated projects API responded."
        }
        $checks += Invoke-UiCheck 'Selected patch' -Fix 'Review the patch log in the setup folder before using the server.' {
            Assert-SelectedPatchCompletion -Plan $plan -Work $work
            "Saved selection $($plan.PatchSelection); checked installation marker, not current file versions."
        }
        $checks += [pscustomobject]@{ Name = 'Manual actions'; Status = 'INFO'; Detail = 'Search is not configured or verified. Review release-specific patch notes and the setup guide for manual steps.' }
    }
    if ($plan.Email -eq 'Capture') {
        $checks += Invoke-UiCheck 'Mail capture' -Fix "Start the scheduled task 'AdoServerLabAutoOrchestrator-SmtpCapture', then check again." {
            $port = (Get-SetupPorts -Plan $plan).MailUi
            $exe = Join-Path $work 'smtp4dev\smtp4dev.exe'
            if (-not (Test-Path -LiteralPath $exe)) { $exe = Join-Path $work 'smtp4dev\Rnwood.Smtp4dev.exe' }
            $version = (Get-Item -LiteralPath $exe -ErrorAction Stop).VersionInfo.ProductVersion
            $messages = Invoke-RestMethod -Uri "http://localhost:$port/api/Messages" -TimeoutSec 5 -ErrorAction Stop
            if ($null -eq $messages) { throw 'SMTP capture API returned no response.' }
            "Installed version $version; message API responded; no test email sent."
        }
        $checks += [pscustomobject]@{ Name = 'Actual DevOps notification'; Status = 'NOT TESTED'; Detail = 'A reachable capture API does not prove an Azure DevOps notification was received.'; Fix = 'Send a test notification from Azure DevOps, then open mail capture and confirm it arrived.' }
    }
    Get-UiCheckReport -Checks $checks -Notice "Read-only check at $(Get-Date -Format 'g'). A completed setup is not a guarantee of current health."
}

function Get-UiSnapshot {
    $work = Join-Path $env:ProgramData 'AdoServerLabAutoOrchestrator'
    $path = Join-Path $work 'state.json'
    $plan = $null
    $result = [ordered]@{
        HasState = $false; Status = 'NotStarted'; Summary = 'No saved setup on this VM.'
        CanResume = $false; Progress = 0; Logs = ''; Error = ''
        DevOpsUrl = ''; MailUrl = ''; Dashboard = ''; Steps = @()
    }
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $plan = Read-SetupState -Path $path
        Assert-SetupPlan -Plan $plan
        $steps = @(Get-SetupSteps -Plan $plan)
        $stage = if ($plan.StageIndex -lt $steps.Count) { $steps[$plan.StageIndex] } else { 'Complete' }
        $result.HasState = $true
        $result.Status = $plan.Status
        $result.Progress = [int](100 * $plan.StageIndex / $steps.Count)
        $ports = Get-SetupPorts -Plan $plan
        $endpoint = if ($plan.Components -eq 'SqlOnly') { 'SQL-only plan; no DevOps URL.' } else { Get-SetupDevOpsUrl -Plan $plan }
        $result.Summary = "$($plan.Version) / $($plan.Components) / $($plan.Email) / $(Get-SetupJoinMode -Plan $plan)`r`nStage: $stage ($($plan.StageIndex)/$($steps.Count)); patch: $($plan.PatchSelection)`r`n$endpoint`r`nSaved ports: HTTPS $($ports.Https), SSH $($ports.Ssh), SMTP $($ports.Smtp), mail UI $($ports.MailUi)"
        $result.Error = $plan.LastError
        $result.Steps = @(Get-UiSteps -Plan $plan)
        if ($plan.Status -eq 'Completed') {
            if ($plan.Components -ne 'SqlOnly') { $result.DevOpsUrl = Get-SetupDevOpsUrl -Plan $plan }
            if ($plan.Email -eq 'Capture') { $result.MailUrl = "http://localhost:$($ports.MailUi)" }
            $result.Dashboard = "Saved setup completed: $($plan.Version) / $($plan.Components); patch $($plan.PatchSelection).`r`nCurrent service health and installed versions have not been checked in this view. Select Check health.`r`nActual DevOps notification: NOT TESTED. Review the setup guide for manual patch/Search steps."
            if ($plan.Components -eq 'SqlOnly') {
                $result.Dashboard = 'Saved SQL-only setup completed. Select Check health to inspect the current SQL service/version and SSMS installation. No DevOps or SMTP components were selected.'
            }
            else {
                if ($plan.Email -ne 'Capture') {
                    $result.Dashboard = $result.Dashboard.Replace('Actual DevOps notification: NOT TESTED.', 'Email capture was not selected.')
                }
                $selected = Get-SelectedSetupPatch -Plan $plan
                if ($null -ne $selected) { $result.Dashboard += "`r`nSelected patch notes: $($selected.Notes)" }
            }
        }
        if ($plan.Version -eq '26H2-RC') { $result.Summary += "`r`n26H2 RELEASE CANDIDATE: pre-release lab setup; no standalone RC patches cataloged." }
        if ($plan.Version -eq '2020.0.2' -and $plan.Components -ne 'SqlOnly') {
            $result.Summary += "`r`n" + (Get-SetupPatchCatalog -Version $plan.Version | Where-Object Number -eq '6').Notes
        }
        if ($plan.Components -ne 'SqlOnly' -and
            (($plan.Version -eq '2020.0.1' -and $plan.PatchSelection -ne 'Skip' -and [int]$plan.PatchSelection -ge 2) -or
             ($plan.Version -eq '2020.1.1' -and $plan.PatchSelection -eq '4'))) {
            $result.Summary += "`r`n" + (Get-SelectedSetupPatch -Plan $plan).Notes
        }
        foreach ($name in @('Version', 'Components', 'Email', 'PatchSelection', 'DomainName')) { $result[$name] = $plan.$name }
        $result.JoinMode = Get-SetupJoinMode -Plan $plan
        $result.DnsHostName = Get-SetupHostName -Plan $plan
        $result.AllowUnsupportedOs = Get-SetupAllowUnsupportedOs -Plan $plan
        if ($result.AllowUnsupportedOs) { $result.Summary += "`r`nLAB OVERRIDE SAVED: OS version/build validation may be bypassed; installation may be unsupported." }
        if ($plan.Status -ne 'Completed') {
            $tasks = @(Get-ScheduledTask -ErrorAction Stop | Where-Object { $_.TaskName -eq 'AdoServerLabAutoOrchestrator-Resume' -and $_.TaskPath -eq '\' })
            $result.CanResume = $tasks.Count -eq 1 -and $tasks[0].State -ne 'Running' -and
                $plan.SetupSid -eq [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        }
    }
    $result.Logs = Get-SetupMonitoringLogs -Work $work -Plan $plan -TailLines 40
    [pscustomobject]$result
}

function ConvertTo-UiDiagnosticText {
    param([string]$Text, [string[]]$SensitiveValues)
    $Text = [regex]::Replace($Text, '(?is)(<(?:password|token|secret|connectionstring)\b[^>]*>).*?(</(?:password|token|secret|connectionstring)>)', '$1[REDACTED]$2')
    $Text = [regex]::Replace($Text, '(?im)(\b(?:[\w-]*(?:password|token|secret)|pwd|api[_-]?key|authorization|connection[ _-]?string)["'']?[ \t]*(?:[:=][ \t]*|[ \t]+))[^\r\n]*', '$1[REDACTED]')
    $Text = [regex]::Replace($Text, '(?i)(https?://)[^/\s@]+@', '$1[REDACTED]@')
    $Text = [regex]::Replace($Text, '(?i)([?&](?:sig|code)=)[^&\s]+', '$1[REDACTED]')
    $Text = [regex]::Replace($Text, '(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b', '[EMAIL]')
    $Text = [regex]::Replace($Text, '\bS-\d-\d+(?:-\d+)+\b', '[SID]')
    $Text = [regex]::Replace($Text, '\b(?:(?:25[0-5]|2[0-4]\d|1\d{2}|[1-9]?\d)\.){3}(?:25[0-5]|2[0-4]\d|1\d{2}|[1-9]?\d)\b', '[IP]')
    $Text = [regex]::Replace($Text, '(?i)(?<![\w:])(?:[0-9a-f]{0,4}:){2,}[0-9a-f:.%]+(?![\w:])', [Text.RegularExpressions.MatchEvaluator]{
        param($match)
        $address = $null
        if ([Net.IPAddress]::TryParse($match.Value, [ref]$address) -and
            $address.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetworkV6) { return '[IP]' }
        return $match.Value
    })
    $Text = [regex]::Replace($Text, '(?i)[A-Z]:\\Users\\[^\\\r\n]+', '[USERPROFILE]')
    foreach ($value in @($SensitiveValues | Where-Object {
        -not [string]::IsNullOrWhiteSpace($_) -and $_ -notin @('WORKGROUP', 'localhost', '.')
    } | Sort-Object -Unique | Sort-Object Length -Descending)) {
        $pattern = '(?i)(?<![\w-])' + [regex]::Escape($value) + '(?![\w-])'
        $Text = [regex]::Replace($Text, $pattern, '[IDENTITY]')
    }
    return $Text
}

function Get-UiDiagnostics {
    $snapshot = Get-UiSnapshot
    $path = Join-Path $env:ProgramData 'AdoServerLabAutoOrchestrator\state.json'
    $sensitive = @($env:USERPROFILE, $env:COMPUTERNAME, $env:USERDOMAIN)
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        $plan = Read-SetupState -Path $path
        $sensitive += @($plan.SetupAccount, $plan.SetupSid, $plan.ComputerName, $plan.DomainName, (Get-SetupHostName -Plan $plan))
    }
    $report = @(
        'AdoServerLabAutoOrchestrator diagnostics'
        "Generated UTC: $([DateTime]::UtcNow.ToString('o'))"
        'Best-effort redaction only. Review and remove sensitive information before sharing.'
        'Nothing is uploaded. Raw state files, full log files and installer payloads are not attached.'
        ''
        "Status: $($snapshot.Status)"
        "Progress: $($snapshot.Progress)%"
        $snapshot.Summary
        ''
        "Saved error: $($snapshot.Error)"
        ''
        'Selected current log tails:'
        $snapshot.Logs
    ) -join "`r`n"
    [pscustomobject]@{ Report = ConvertTo-UiDiagnosticText -Text $report -SensitiveValues $sensitive }
}

if ($Mode -eq 'Metadata') {
    $computer = Get-CimInstance Win32_ComputerSystem
    $os = Get-CimInstance Win32_OperatingSystem
    $releases = @(foreach ($version in @('2020-RTW', '2020.0.1', '2020.0.2', '2020.1', '2020.1.1', '2020', '2022-RTW', '2022.0.1', '2022.1', '2022', '26H2-RC', '25H2')) {
        $release = Get-SetupRelease -Version $version
        $supported = $true
        $reason = ''
        try { Assert-SetupOperatingSystem -Version $version -Os $os }
        catch [NotSupportedException] { $supported = $false; $reason = $_.Exception.Message }
        $canOverride = $false
        $overrideReason = ''
        if (-not $supported) {
            try {
                Assert-SetupOperatingSystem -Version $version -Os $os -AllowUnsupportedOs -WarningAction SilentlyContinue
                $canOverride = $true
            }
            catch [NotSupportedException] { $overrideReason = $_.Exception.Message }
        }
        [pscustomobject]@{
            Version = $version; SqlYear = $release.SqlYear; Supported = $supported
            LatestPatchNumber = $release.LatestPatchNumber
            UnsupportedReason = $reason
            CanOverrideOs = $canOverride; OverrideBlockedReason = $overrideReason
            Patches = @(Get-SetupPatchCatalog -Version $version | Select-Object Number, Installable, Notes)
        }
    })
    [pscustomobject]@{
        Domain = $computer.Domain; Account = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        ServerAllowed = $computer.DomainRole -lt 4 -and $os.ProductType -in @(1, 3)
        ClientOs = $os.ProductType -eq 1
        LegacySsms = $os.ProductType -eq 1 -and [int]$os.BuildNumber -lt 22000
        JoinedDomain = [bool]$computer.PartOfDomain; ComputerName = $computer.Name
        Os = $os.Caption; Releases = $releases
    } | ConvertTo-Json -Depth 6 -Compress
}
elseif ($Mode -eq 'Diagnostics') { Get-UiDiagnostics | ConvertTo-Json -Depth 4 -Compress }
elseif ($Mode -eq 'Readiness') { Get-UiReadiness -Options ($OptionsJson | ConvertFrom-Json) | ConvertTo-Json -Depth 4 -Compress }
elseif ($Mode -eq 'Health') { Get-UiHealth | ConvertTo-Json -Depth 4 -Compress }
else { Get-UiSnapshot | ConvertTo-Json -Depth 4 -Compress }
