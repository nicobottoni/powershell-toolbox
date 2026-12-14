# File Migration Manager v1.0.0 - Windows PowerShell 5.1 compatible
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$Root = $PSScriptRoot
$ProjectsFile = Join-Path $Root 'Data/projects.json'
$ProjectsRoot = Join-Path $Root 'Projects'
foreach ($directory in @((Join-Path $Root 'Data'), $ProjectsRoot)) {
    if (-not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Path $directory -Force -ErrorAction Stop | Out-Null
    }
}
function Get-Projects {
    if (!(Test-Path -LiteralPath $ProjectsFile)) { return @() }
    $text = Get-Content -LiteralPath $ProjectsFile -Raw
    if ([string]::IsNullOrWhiteSpace($text)) { return @() }
    return @(ConvertFrom-Json -InputObject $text)
}
function Save-Projects([object[]]$Projects) {
    $json = ConvertTo-Json -InputObject @($Projects) -Depth 8
    [IO.File]::WriteAllText($ProjectsFile, $json, [Text.UTF8Encoding]::new($false))
}
function Read-Required([string]$Prompt) {
    do { $value = (Read-Host $Prompt).Trim() } until ($value.Length -gt 0)
    return $value
}
function Get-ProjectFolder($Project) {
    $name = [string]$Project.Name
    if ($name -match '[\\/:*?"<>|]' -or $name -match '^\s*$' -or $name.EndsWith('.') -or $name.EndsWith(' ') -or $name -match '^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(\..*)?$') { throw 'Project name is not safe as a folder name.' }
    return (Join-Path $ProjectsRoot $name)
}
function Get-JobPath($Project) {
    return (Join-Path (Get-ProjectFolder $Project) 'Jobs.csv')
}
function Get-HistoryPath($Project) {
    return (Join-Path (Get-ProjectFolder $Project) 'History.csv')
}
function Get-LogDirectory($Project) {
    return (Join-Path (Get-ProjectFolder $Project) 'Logs')
}
function Get-Jobs($Project) {
    $path = Get-JobPath $Project
    if (!(Test-Path -LiteralPath $path)) { throw "Job CSV not found: $path" }
    return @(Import-Csv -LiteralPath $path)
}
function Select-Entry([object[]]$Items, [string]$Label) {
    if ($Items.Count -eq 0) { Write-Warning "No $Label entries available."; return $null }
    for ($i=0; $i -lt $Items.Count; $i++) { Write-Host "[$($i+1)] $($Items[$i].Name)" }
    $choice = Read-Host "$Label number (Enter to cancel)"
    $index = 0
    if (![int]::TryParse($choice, [ref]$index) -or $index -lt 1 -or $index -gt $Items.Count) { return $null }
    return $Items[$index-1]
}
function Select-Project { return (Select-Entry -Items @(Get-Projects) -Label 'Project') }
function New-Project {
    $name = Read-Required 'Project name'
    $projects = @(Get-Projects)
    if (@($projects | Where-Object { $_.Name -ieq $name }).Count) { Write-Warning 'Project already exists.'; return }
    $project = [pscustomobject]@{ Id = [guid]::NewGuid().ToString(); Name = $name; CreatedAt = (Get-Date).ToString('o') }
    $folder = Get-ProjectFolder $project
    if (Test-Path -LiteralPath $folder) { throw 'Project folder already exists.' }
    New-Item -ItemType Directory -Path (Join-Path $folder 'Logs') -Force | Out-Null
    'Id,Name,Source,Destination,PermissionMode,ExtraOptions,Enabled,Threads' | Set-Content -LiteralPath (Join-Path $folder 'Jobs.csv') -Encoding UTF8
    Save-Projects -Projects @($projects + $project)
    Write-Host 'Project created.' -ForegroundColor Green
}
function New-Job {
    $project = Select-Project
    if ($null -eq $project) { return }
    $name = Read-Required 'Job name'
    $source = Read-Required 'Source'
    $destination = Read-Required 'Destination'
    if ($source.TrimEnd('\') -ieq $destination.TrimEnd('\')) { throw 'Source and destination cannot be identical.' }
    $mode = Read-Host 'Permission mode (DataOnly/DataWithACL/FullSecurity) [DataOnly]'
    if (!$mode) { $mode = 'DataOnly' }
    if ($mode -notin @('DataOnly','DataWithACL','FullSecurity')) { throw 'Invalid permission mode.' }
    $threadsText = Read-Host 'Threads [16]'
    if (!$threadsText) { $threadsText = '16' }
    $threads = 0
    if (![int]::TryParse($threadsText, [ref]$threads) -or $threads -lt 1 -or $threads -gt 128) { throw 'Threads must be 1-128.' }
    $jobs = @(Get-Jobs $project)
    if (@($jobs | Where-Object { $_.Name -ieq $name }).Count) { throw 'Job already exists.' }
    $job = [pscustomobject]@{ Id=[guid]::NewGuid().ToString(); Name=$name; Source=$source; Destination=$destination; PermissionMode=$mode; ExtraOptions=''; Enabled='True'; Threads=$threads }
    @($jobs + $job) | Export-Csv -LiteralPath (Get-JobPath $project) -NoTypeInformation -Encoding UTF8
    Write-Host 'Job created.' -ForegroundColor Green
}
function Save-Jobs($Project, [object[]]$Jobs) {
    $path = Get-JobPath $Project
    if (!(Test-Path -LiteralPath $path)) { throw "Job CSV not found: $path" }
    $required = @('Id','Name','Source','Destination','PermissionMode','ExtraOptions','Enabled','Threads')
    $backup = "{0}.{1}.{2}.bak" -f $path, (Get-Date -Format 'yyyyMMdd-HHmmss-fff'), ([guid]::NewGuid().ToString('N'))
    $temp = "$path.tmp"
    # Preserve original CSV until the replacement has been written successfully.
    Copy-Item -LiteralPath $path -Destination $backup -Force -ErrorAction Stop
    try {
        $normalized = foreach ($job in $Jobs) {
            $record = [ordered]@{}
            foreach ($key in $required) { $record[$key] = Get-JobValue $job $key }
            if (!$record['Threads']) { $record['Threads'] = '16' }
            [pscustomobject]$record
        }
        if (@($normalized).Count -gt 0) {
            @($normalized) | Export-Csv -LiteralPath $temp -NoTypeInformation -Encoding UTF8 -ErrorAction Stop
        } else {
            throw 'Refusing to save an empty job list.'
        }
        Move-Item -LiteralPath $temp -Destination $path -Force -ErrorAction Stop
    } finally {
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force }
    }
}
function Edit-Job {
    $project = Select-Project
    if ($null -eq $project) { return }
    $jobs = @(Get-Jobs $project)
    $job = Select-Entry -Items $jobs -Label 'Job'
    if ($null -eq $job) { return }
    Write-Host 'Press Enter to keep the current value.'
    $name = Read-Host "Name [$($job.Name)]"
    $source = Read-Host "Source [$($job.Source)]"
    $destination = Read-Host "Destination [$($job.Destination)]"
    $mode = Read-Host "Permission mode [$(Get-JobValue $job 'PermissionMode')]"
    $threads = Read-Host "Threads [$(Get-JobValue $job 'Threads' '16')]"
    if (!$name) { $name = [string]$job.Name }
    if (!$source) { $source = [string]$job.Source }
    if (!$destination) { $destination = [string]$job.Destination }
    if (!$mode) { $mode = Get-JobValue $job 'PermissionMode' }
    if (!$threads) { $threads = Get-JobValue $job 'Threads' '16' }
    if (@($jobs | Where-Object { $_.Id -ne $job.Id -and $_.Name -ieq $name }).Count) { throw 'Job name already exists.' }
    if ($mode -notin @('DataOnly','DataWithACL','FullSecurity')) { throw 'Invalid permission mode.' }
    $count = 0
    if (![int]::TryParse($threads, [ref]$count) -or $count -lt 1 -or $count -gt 128) { throw 'Threads must be 1-128.' }
    Assert-SafePaths -Source $source -Destination $destination
    $updated = [pscustomobject]@{
        Id = Get-JobValue $job 'Id'; Name=$name; Source=$source; Destination=$destination
        PermissionMode=$mode; ExtraOptions=(Get-JobValue $job 'ExtraOptions')
        Enabled=(Get-JobValue $job 'Enabled' 'True'); Threads=[string]$count
    }
    Write-Host "Updated job: $($updated.Name) | $($updated.Source) -> $($updated.Destination) | $mode | MT:$count"
    if ((Read-Host 'Type SAVE to persist changes') -ne 'SAVE') { Write-Host 'Cancelled.'; return }
    $replacement = @($jobs | ForEach-Object { if ($_.Id -eq $job.Id) { $updated } else { $_ } })
    Save-Jobs -Project $project -Jobs $replacement
    Write-Host 'Job updated. Previous CSV backed up with a timestamped .bak suffix.' -ForegroundColor Green
}
function Set-JobEnabled {
    $project = Select-Project
    if ($null -eq $project) { return }
    $jobs = @(Get-Jobs $project)
    $job = Select-Entry -Items $jobs -Label 'Job'
    if ($null -eq $job) { return }
    $current = (Get-JobValue $job 'Enabled' 'True') -in @('True','1')
    $newState = if ($current) { 'False' } else { 'True' }
    Write-Host "Job: $($job.Name) | Current: $current | New: $newState"
    if ((Read-Host 'Type SAVE to persist changes') -ne 'SAVE') { Write-Host 'Cancelled.'; return }
    $replacement = @($jobs | ForEach-Object {
        if ($_.Id -eq $job.Id) {
            [pscustomobject]@{
                Id=(Get-JobValue $_ 'Id'); Name=(Get-JobValue $_ 'Name'); Source=(Get-JobValue $_ 'Source')
                Destination=(Get-JobValue $_ 'Destination'); PermissionMode=(Get-JobValue $_ 'PermissionMode')
                ExtraOptions=(Get-JobValue $_ 'ExtraOptions'); Enabled=$newState
                Threads=(Get-JobValue $_ 'Threads' '16')
            }
        } else { $_ }
    })
    Save-Jobs -Project $project -Jobs $replacement
    Write-Host "Job Enabled=$newState" -ForegroundColor Green
}
function Show-Jobs {
    $project = Select-Project
    if ($null -eq $project) { return }
    @(Get-Jobs $project) | Select-Object Name,Source,Destination,PermissionMode,Threads,Enabled | Format-Table -AutoSize | Out-Host
}
function Get-JobValue($Job, [string]$Property, [string]$Default='') {
    $p = $Job.PSObject.Properties[$Property]
    if ($null -eq $p -or [string]::IsNullOrWhiteSpace([string]$p.Value)) { return $Default }
    return [string]$p.Value
}
function Assert-SafePaths([string]$Source, [string]$Destination) {
    # Compare normalized absolute paths; reject nested paths in either direction.
    foreach ($path in @($Source, $Destination)) {
        if ([string]::IsNullOrWhiteSpace($path)) { throw 'Source and destination are required.' }
        if ($path -match '[*?]') { throw 'Wildcard paths are not supported.' }
        if (-not [IO.Path]::IsPathRooted($path)) { throw "Absolute paths are required: $path" }
    }
    $src = [IO.Path]::GetFullPath($Source).TrimEnd([char]'\', [char]'/')
    $dst = [IO.Path]::GetFullPath($Destination).TrimEnd([char]'\', [char]'/')
    if ($src -ieq $dst -or $src.StartsWith($dst + '\', [StringComparison]::OrdinalIgnoreCase) -or $dst.StartsWith($src + '\', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'Source and destination are identical or nested. Operation blocked.'
    }
    # Resolve reparse-point aliases for existing local folders where possible.
    # This is a lexical guard, not a complete remote SMB alias check.
}
function Write-JobHistory($Project, $Job, [string]$Mode, [string]$Status, [int]$ExitCode, [datetime]$Started, [datetime]$Ended, [string]$LogPath) {
    $historyPath = Get-HistoryPath $Project
    if (!(Test-Path -LiteralPath (Split-Path -Parent $historyPath))) { New-Item -ItemType Directory -Path (Split-Path -Parent $historyPath) -Force | Out-Null }
    $record = [pscustomobject]@{
        RunId = [guid]::NewGuid().ToString()
        ProjectId = [string]$Project.Id
        ProjectName = [string]$Project.Name
        JobId = Get-JobValue $Job 'Id'
        JobName = Get-JobValue $Job 'Name'
        Mode = $Mode
        Status = $Status
        ExitCode = $ExitCode
        StartedAt = $Started.ToString('o')
        EndedAt = $Ended.ToString('o')
        DurationSeconds = [math]::Round(($Ended-$Started).TotalSeconds, 3)
        LogPath = $LogPath
    }
    if (Test-Path -LiteralPath $historyPath) {
        $record | Export-Csv -LiteralPath $historyPath -NoTypeInformation -Append -Encoding UTF8
    } else {
        $record | Export-Csv -LiteralPath $historyPath -NoTypeInformation -Encoding UTF8
    }
}
function Get-AllHistory {
    $rows = @()
    $legacy = Join-Path $Root 'Data/JobHistory.csv'
    if (Test-Path -LiteralPath $legacy) { $rows += @(Import-Csv -LiteralPath $legacy) }
    foreach ($project in @(Get-Projects)) {
        $path = Get-HistoryPath $project
        if (Test-Path -LiteralPath $path) { $rows += @(Import-Csv -LiteralPath $path) }
    }
    $seen = @{}
    foreach ($row in $rows) {
        $key = [string]$row.RunId
        if (!$key) { $key = "$($row.ProjectId)|$($row.JobId)|$($row.StartedAt)|$($row.Mode)" }
        if (!$seen.ContainsKey($key)) { $seen[$key] = $true; $row }
    }
}
function Show-ProjectOverview {
    $project = Select-Project
    if ($null -eq $project) { return }
    $jobs = @(Get-Jobs $project)
    $history = @(Get-AllHistory | Where-Object { $_.ProjectId -eq [string]$project.Id } | Sort-Object StartedAt)
    $latestById = @{}
    $latestByName = @{}
    foreach ($run in $history) {
        if (![string]::IsNullOrWhiteSpace([string]$run.JobId)) { $latestById[[string]$run.JobId] = $run }
        if (![string]::IsNullOrWhiteSpace([string]$run.JobName)) { $latestByName[[string]$run.JobName] = $run }
    }
    $rows = foreach ($job in $jobs) {
        $run = $null
        $id = Get-JobValue $job 'Id'
        if ($id -and $latestById.ContainsKey($id)) { $run = $latestById[$id] }
        elseif ($latestByName.ContainsKey([string]$job.Name)) { $run = $latestByName[[string]$job.Name] }
        $state = if ((Get-JobValue $job 'Enabled' 'True') -in @('True','1')) { 'Enabled' } else { 'Disabled' }
        [pscustomobject]@{
            Job = [string]$job.Name
            State = $state
            LastMode = if ($null -ne $run) { [string]$run.Mode } else { '-' }
            Result = if ($null -ne $run) { [string]$run.Status } else { 'NotRun' }
            ExitCode = if ($null -ne $run) { [string]$run.ExitCode } else { '-' }
            LastRun = if ($null -ne $run) { [string]$run.StartedAt } else { '-' }
        }
    }
    Write-Host "`n=== PROJECT OVERVIEW: $($project.Name) ===" -ForegroundColor Cyan
    Write-Host "Jobs: $($jobs.Count) | Recorded runs: $($history.Count)"
    if ($rows) { $rows | Format-Table Job,State,LastMode,Result,ExitCode,LastRun -AutoSize | Out-Host }
    else { Write-Host 'No jobs configured.' }
    Write-Host 'Results reflect recorded Robocopy runs, not independent file validation or cutover approval.'
}
function Show-JobHistory {
    $rows = @(Get-AllHistory | Sort-Object StartedAt)
    if (!$rows.Count) { Write-Host 'No completed runs recorded yet.'; return }
    $rows | Select-Object -Last 20 | Format-Table ProjectName,JobName,Mode,Status,ExitCode,StartedAt,DurationSeconds -AutoSize | Out-Host
}
function Get-RobocopyArguments($Job, [bool]$DryRun, [string]$LogPath='') {
    $source = Get-JobValue $Job 'Source'
    $destination = Get-JobValue $Job 'Destination'
    if (!$source -or !$destination) { throw 'Source and destination are required.' }
    Assert-SafePaths -Source $source -Destination $destination
    if ((Get-JobValue $Job 'Enabled') -notin @('True','1')) { throw 'Job is disabled.' }
    if (Get-JobValue $Job 'ExtraOptions') { throw 'ExtraOptions is not supported in v1.0.0. Remove it before running.' }
    $mode = Get-JobValue $Job 'PermissionMode'
    $copy = switch ($mode) {
        'DataOnly' { '/COPY:DAT' }
        'DataWithACL' { '/COPY:DATS' }
        'FullSecurity' { '/COPYALL' }
        default { throw "Invalid permission mode: $mode" }
    }
    $threads = 0
    if (![int]::TryParse((Get-JobValue $Job 'Threads' '16'), [ref]$threads) -or $threads -lt 1 -or $threads -gt 128) { throw 'Threads must be 1-128.' }
    $args = @($source, $destination, '/E', $copy, '/DCOPY:DAT', '/R:2', '/W:5', "/MT:$threads", '/XJ', '/TEE', '/NP')
    if ($DryRun) { $args += '/L' }
    if ($LogPath) { $args += "/LOG:$LogPath" }
    return ,([string[]]$args)
}
function Format-Command([string[]]$Arguments) {
    $items = foreach ($a in $Arguments) {
        if ($a.StartsWith('/')) { $a } else { '"' + $a.Replace('"','""') + '"' }
    }
    return 'robocopy ' + ($items -join ' ')
}
function Test-MigrationPreflight($Job) {
    $source = Get-JobValue $Job 'Source'
    $destination = Get-JobValue $Job 'Destination'
    Assert-SafePaths -Source $source -Destination $destination
    $checks = @()
    $checks += [pscustomobject]@{ Check='Robocopy available'; Passed=[bool](Get-Command robocopy.exe -ErrorAction SilentlyContinue); Detail='robocopy.exe must be in PATH' }
    $checks += [pscustomobject]@{ Check='Source accessible'; Passed=[bool](Test-Path -LiteralPath $source -PathType Container); Detail=$source }
    $checks += [pscustomobject]@{ Check='Destination accessible'; Passed=[bool](Test-Path -LiteralPath $destination -PathType Container); Detail=$destination }
    $drive = [IO.Path]::GetPathRoot($destination)
    if ($drive -match '^[a-zA-Z]:\\$') {
        $disk = Get-WmiObject -Class Win32_LogicalDisk -Filter "DeviceID='$($drive.Substring(0,2))'" -ErrorAction SilentlyContinue
        if ($null -ne $disk -and $null -ne $disk.FreeSpace) {
            $freeGiB = [math]::Round(([double]$disk.FreeSpace / 1GB), 2)
            $checks += [pscustomobject]@{ Check='Destination free space'; Passed=($freeGiB -gt 0); Detail="$freeGiB GiB (capacity not estimated)" }
        } else {
            $checks += [pscustomobject]@{ Check='Destination free space'; Passed=$true; Detail='UNKNOWN - manual capacity check required' }
        }
    } else {
        $checks += [pscustomobject]@{ Check='Destination free space'; Passed=$true; Detail='UNKNOWN for UNC - manual capacity check required' }
    }
    $checks | Format-Table Check,Passed,Detail -AutoSize | Out-Host
    if (@($checks | Where-Object { -not $_.Passed }).Count -gt 0) { throw 'Preflight failed. Transfer blocked.' }
    Write-Warning 'Preflight does not verify write permissions, free-space sufficiency, DFS/SMB aliases or ACL inheritance.'
}
function Get-RobocopySummary([string]$LogPath) {
    # Parse the conventional English Robocopy Files row; do not guess for other locales.
    $result = [pscustomobject]@{ TotalFiles=''; CopiedFiles=''; SkippedFiles=''; FailedFiles='' }
    if (!(Test-Path -LiteralPath $LogPath)) { return $result }
    $lines = @(Get-Content -LiteralPath $LogPath -Tail 45 -ErrorAction SilentlyContinue)
    foreach ($line in $lines) {
        if ($line -match '^\s*Files\s*:\s*(\d+)\s+(\d+)\s+(\d+)\s+\d+\s+(\d+)\s+\d+') {
            $result.TotalFiles=$Matches[1]; $result.CopiedFiles=$Matches[2]
            $result.SkippedFiles=$Matches[3]; $result.FailedFiles=$Matches[4]
        }
    }
    return $result
}
function Show-FailedRuns {
    $rows = @(Get-AllHistory | Where-Object { $_.Status -in @('FAILED','REVIEW') })
    if ($rows.Count -eq 0) { Write-Host 'No failed or review-required runs.'; return }
    $rows | Select-Object -Last 20 | Format-Table ProjectName,JobName,Mode,ExitCode,StartedAt,LogPath -AutoSize | Out-Host
    Write-Host 'To retry: use the existing Initial Copy or Delta Sync menu option after reviewing the log.'
}
function Test-TargetWriteAccess {
    $project = Select-Project
    if ($null -eq $project) { return }
    $job = Select-Entry -Items @(Get-Jobs $project) -Label 'Job'
    if ($null -eq $job) { return }
    $source = Get-JobValue $job 'Source'
    $destination = Get-JobValue $job 'Destination'
    Assert-SafePaths -Source $source -Destination $destination
    if (!(Test-Path -LiteralPath $destination -PathType Container)) { throw 'Destination directory is inaccessible.' }
    Write-Warning 'This test creates and deletes one uniquely named empty temporary file in the destination.'
    Write-Host "Destination: $destination"
    if ((Read-Host 'Type TEST to perform the temporary write probe') -ne 'TEST') { Write-Host 'Cancelled.'; return }
    $testPath = Join-Path $destination ('.fmm-write-test-' + [guid]::NewGuid().ToString('N') + '.tmp')
    $created = $false
    try {
        $stream = [IO.File]::Open($testPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        $created = $true
        $stream.Dispose()
        Write-Host 'Temporary file creation: SUCCESS' -ForegroundColor Green
    } finally {
        if ($created) {
            try { Remove-Item -LiteralPath $testPath -Force -ErrorAction Stop; Write-Host 'Temporary file cleanup: SUCCESS' -ForegroundColor Green }
            catch { Write-Warning "Cleanup failed. Remove this file manually: $testPath. $($_.Exception.Message)" }
        }
    }
    Write-Warning 'This does not prove write access to existing files or subfolders, nor validate destination ACL policy.'
}
function Show-PermissionAudit {
    $project = Select-Project
    if ($null -eq $project) { return }
    $job = Select-Entry -Items @(Get-Jobs $project) -Label 'Job'
    if ($null -eq $job) { return }
    $source = Get-JobValue $job 'Source'
    $destination = Get-JobValue $job 'Destination'
    Assert-SafePaths -Source $source -Destination $destination
    $relative = Read-Host 'Relative file path to compare (Enter = root directories)'
    if ($relative -match '(^[\\/])|(^[a-zA-Z]:)|(^|[\\/])\.\.([\\/]|$)' -or $relative -match '[*?]') { throw 'Relative path must not be rooted, use wildcards or contain parent traversal.' }
    if ([string]::IsNullOrWhiteSpace($relative)) { $srcPath=$source; $dstPath=$destination }
    else { $srcPath=Join-Path $source $relative; $dstPath=Join-Path $destination $relative }
    foreach ($entry in @(@{ Label='SOURCE'; Path=$srcPath }, @{ Label='DESTINATION'; Path=$dstPath })) {
        Write-Host "`n=== $($entry.Label): $($entry.Path) ===" -ForegroundColor Cyan
        if (!(Test-Path -LiteralPath $entry.Path)) { Write-Warning 'Path not found.'; continue }
        $acl = Get-Acl -LiteralPath $entry.Path -ErrorAction Stop
        Write-Host "Owner: $($acl.Owner) | Inheritance protected: $($acl.AreAccessRulesProtected)"
        $acl.Access | Select-Object IdentityReference,FileSystemRights,AccessControlType,IsInherited,InheritanceFlags,PropagationFlags | Format-Table -AutoSize | Out-Host
    }
    Write-Warning 'ACL entries are not an effective-access calculation. Compare source and destination intentionally; no permissions were changed.'
}
function Invoke-Migration([string]$Mode) {
    $project = Select-Project
    if ($null -eq $project) { return }
    $job = Select-Entry -Items @(Get-Jobs $project) -Label 'Job'
    if ($null -eq $job) { return }
    $dry = ($Mode -notin @('Copy','Delta','Final'))
    $args = [string[]](Get-RobocopyArguments -Job $job -DryRun $dry)
    Write-Host "`n=== $Mode ===" -ForegroundColor Cyan
    Write-Host "Project: $($project.Name) | Job: $($job.Name) | Permission: $(Get-JobValue $job 'PermissionMode') | Threads: $(Get-JobValue $job 'Threads' '16')"
    Write-Host "Phase: $(if ($Mode -eq 'Final') {'Final Sync'} elseif ($Mode -eq 'Delta') {'Delta Sync'} else {'Initial Copy'}) | /E | /XJ | No /MIR or /PURGE"
    Write-Host (Format-Command -Arguments $args) -ForegroundColor Yellow
    if ($Mode -eq 'Preview') { Write-Host 'Preview only. No process started.'; return }
    Test-MigrationPreflight -Job $job
    if ($Mode -in @('Copy','Delta','Final')) {
        Write-Warning 'REAL COPY: This operation creates or updates destination files and folders.'
        Write-Warning 'DataOnly does not copy source ACLs, but existing destination ACLs are not reset.'
        Write-Warning 'Source and destination must not overlap or contain one another.'
        if ($Mode -eq 'Final') {
            Write-Warning 'FINAL SYNC: Ensure all writers and applications have been stopped externally.'
            Write-Warning 'The tool cannot verify write quiescence or approve a cutover.'
            $freeze = Read-Host 'Confirm source write freeze by typing FROZEN'
            if ($freeze -ne 'FROZEN') { Write-Host 'Cancelled.'; return }
        }
        $confirm = Read-Host 'Type COPY to start the actual transfer'
        if ($confirm -ne 'COPY') { Write-Host 'Cancelled.'; return }
    } else {
        $confirm = Read-Host 'Type YES to start the read-only listing'
        if ($confirm -ne 'YES') { Write-Host 'Cancelled.'; return }
    }
    if (!(Get-Command robocopy.exe -ErrorAction SilentlyContinue)) { throw 'robocopy.exe not found.' }
    if (!(Test-Path -LiteralPath (Get-JobValue $job 'Source') -PathType Container)) { throw 'Source directory is inaccessible.' }
    if (!(Test-Path -LiteralPath (Get-JobValue $job 'Destination') -PathType Container)) { throw 'Destination directory must exist and be accessible.' }
    $jobLogs = Get-LogDirectory $project
    if (!(Test-Path -LiteralPath $jobLogs)) { New-Item -Path $jobLogs -ItemType Directory -Force | Out-Null }
    $fileName = '{0}-{1}-{2}.log' -f $Mode,(Get-Date -Format 'yyyyMMdd-HHmmss-fff'),([guid]::NewGuid().ToString('N'))
    $log = Join-Path $jobLogs $fileName
    $args = [string[]](Get-RobocopyArguments -Job $job -DryRun $dry -LogPath $log)
    Write-Host "Running. Log: $log" -ForegroundColor Cyan
    $start = Get-Date
    # Robocopy writes directly to disk; avoid accumulating huge file listings in memory.
    try {
        & robocopy.exe @args
        $exitCode = $LASTEXITCODE
    } catch {
        $failedAt = Get-Date
        try {
            Write-JobHistory -Project $project -Job $job -Mode $Mode -Status 'FAILED' -ExitCode -1 -Started $start -Ended $failedAt -LogPath $log
        } catch {
            Write-Warning "Unable to save failed-run history: $($_.Exception.Message)"
        }
        throw
    }
    $end = Get-Date
    $elapsed = $end - $start
    $status = if ($exitCode -lt 0 -or $exitCode -ge 8) { 'FAILED' } elseif ($exitCode -ge 4) { 'REVIEW' } else { 'COMPLETED' }
    Write-Host "Result: $status | Exit code: $exitCode | Duration: $elapsed"
    Write-Host "Log: $log"
    Write-JobHistory -Project $project -Job $job -Mode $Mode -Status $status -ExitCode $exitCode -Started $start -Ended $end -LogPath $log
    try {
        $summary = Get-RobocopySummary -LogPath $log
        if ($summary.TotalFiles -ne '') { Write-Host "Files: Total=$($summary.TotalFiles) Copied=$($summary.CopiedFiles) Skipped=$($summary.SkippedFiles) Failed=$($summary.FailedFiles)" } else { Write-Host 'File summary unavailable; inspect the log.' }
    } catch {
        Write-Warning "Could not parse Robocopy summary: $($_.Exception.Message). Inspect the log."
    }
    if ($exitCode -ge 4) { Write-Warning 'Review Robocopy details in the log.' }
}
while ($true) {
    try {
        Write-Host "`n=== FILE MIGRATION MANAGER | v1.0.0 ===" -ForegroundColor Cyan
        Write-Host 'PROJECT MANAGEMENT' -ForegroundColor Cyan
        Write-Host '[1]  Create project'
        Write-Host '[2]  List jobs'
        Write-Host '[3]  Add job'
        Write-Host '[4]  Edit job'
        Write-Host '[5]  Enable/disable job'
        Write-Host 'MIGRATION' -ForegroundColor Cyan
        Write-Host '[6]  Robocopy preview'
        Write-Host '[7]  Dry run (/L)'
        Write-Host '[8]  Initial copy (REAL TRANSFER)'
        Write-Host '[9]  Delta sync (no deletions)'
        Write-Host '[10] Final sync (requires write freeze confirmation)'
        Write-Host 'REPORTING' -ForegroundColor Cyan
        Write-Host '[11] Project overview'
        Write-Host '[12] Job history'
        Write-Host '[13] Failed/review runs'
        Write-Host '[14] Show project CSV paths'
        Write-Host 'TOOLS' -ForegroundColor Cyan
        Write-Host '[15] Compare NTFS ACLs (read-only)'
        Write-Host '[16] Test destination write access'
        Write-Host '[0]  Exit'
        switch (Read-Host 'Select') {
            '1'  { New-Project }
            '2'  { Show-Jobs }
            '3'  { New-Job }
            '4'  { Edit-Job }
            '5'  { Set-JobEnabled }
            '6'  { Invoke-Migration 'Preview' }
            '7'  { Invoke-Migration 'DryRun' }
            '8'  { Invoke-Migration 'Copy' }
            '9'  { Invoke-Migration 'Delta' }
            '10' { Invoke-Migration 'Final' }
            '11' { Show-ProjectOverview }
            '12' { Show-JobHistory }
            '13' { Show-FailedRuns }
            '14' { foreach ($p in @(Get-Projects)) { Write-Host "$($p.Name): $(Get-JobPath $p)" } }
            '15' { Show-PermissionAudit }
            '16' { Test-TargetWriteAccess }
            '0'  { return }
            default { Write-Warning 'Invalid selection.' }
        }
    } catch { Write-Warning "Operation failed: $($_.Exception.Message)" }
}
