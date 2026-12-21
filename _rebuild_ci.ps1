# Rebuilds HL7LT IGs on build.fhir.org. See REBUILD.md.
# Keep in step with _rebuild_ci.sh. Works in Windows PowerShell 5.1 and PowerShell 7.
#
#   .\_rebuild_ci.ps1 -Status [ig ...]    Show the state of the builds, change nothing
#   .\_rebuild_ci.ps1 [-NoWait] all       Rebuild every IG, stage by stage
#   .\_rebuild_ci.ps1 [-NoWait] ig ...    Rebuild the named IGs, e.g. eu base cvd
param(
    [Parameter(Position = 0, ValueFromRemainingArguments = $true)][string[]]$Ig,
    [switch]$Status,
    [switch]$NoWait,
    [int]$PollSeconds = 30,
    [int]$TimeoutMinutes = 30
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$Org = 'HL7LT'
$Branch = 'main'
$TriggerUrl = 'https://us-central1-fhir-org-starter-project.cloudfunctions.net/ig-commit-trigger'
$BuildUrl = "https://build.fhir.org/ig/$Org"
# Builds look up "current" dependencies in this index, which is updated about a minute after a build.
$IndexUrl = 'https://build.fhir.org/ig/qas.json'

# Dependency order: each stage needs the packages of the stages before it.
$Stages = @(
    @('ig-eu-ehds'),
    @('ig-lt-base'),
    @('ig-lt-lab', 'ig-lt-lifestyle', 'ig-lt-vitalsigns'),
    @('ig-lt-breast', 'ig-lt-cervical', 'ig-lt-colorectal', 'ig-lt-cvd', 'ig-lt-lung', 'ig-lt-prostate', 'ig-lt-espbi')
)

# Last-Modified of a URL as a sortable "yyyy-MM-dd HH:mm:ss" in UTC; empty if the page doesn't exist.
function Get-Modified([string]$Url) {
    try {
        $response = Invoke-WebRequest -Uri $Url -Method Head -UseBasicParsing -TimeoutSec 30
    } catch {
        $failed = $null
        if ($_.Exception.PSObject.Properties['Response']) { $failed = $_.Exception.Response }
        if ($failed -and [int]$failed.StatusCode -eq 404) { return '' }
        throw
    }
    $value = [string](@($response.Headers['Last-Modified'])[0])
    $date = [DateTimeOffset]::Parse($value, [Globalization.CultureInfo]::InvariantCulture)
    return $date.UtcDateTime.ToString('yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture)
}

function Get-BuildState([string]$Repo) {
    return [pscustomobject]@{
        Repo     = $Repo
        OkAt     = Get-Modified "$BuildUrl/$Repo/branches/$Branch/qa.json"
        FailedAt = Get-Modified "$BuildUrl/$Repo/branches/$Branch/failure/build.log"
    }
}

# Prints the state and returns $true only if the latest build succeeded.
function Show-BuildState($State) {
    $repo = $State.Repo
    if (-not $State.OkAt -and -not $State.FailedAt) {
        Write-Host "MISSING  $repo  no build on the server"
        return $false
    }
    if ([string]::CompareOrdinal($State.FailedAt, $State.OkAt) -gt 0) {
        $old = ''
        if ($State.OkAt) { $old = " (site still shows the build of $($State.OkAt))" }
        Write-Host "FAILED   $repo  $($State.FailedAt) UTC$old"
        $log = "$BuildUrl/$repo/branches/$Branch/failure/build.log"
        try {
            $response = Invoke-WebRequest -Uri $log -UseBasicParsing -TimeoutSec 60
            $text = $response.Content
            if ($text -is [byte[]]) { $text = [Text.Encoding]::UTF8.GetString($text) }
            $missing = @([regex]::Matches($text, 'Failed to load ([a-z0-9.-]+#[A-Za-z0-9.-]+)') |
                ForEach-Object { $_.Groups[1].Value.TrimEnd('.') } | Sort-Object -Unique)
            if ($missing.Count -gt 0) { Write-Host "         packages not found: $($missing -join ' ')" }
        } catch {
            Write-Host "         could not read the log: $($_.Exception.Message)"
        }
        Write-Host "         log: $log"
        return $false
    }
    Write-Host "OK       $repo  $($State.OkAt) UTC  $BuildUrl/$repo/"
    return $true
}

function Start-Build([string]$Repo) {
    $body = @{ ref = "refs/heads/$Branch"; repository = @{ full_name = "$Org/$Repo" } } | ConvertTo-Json -Compress
    try {
        $response = Invoke-RestMethod -Uri $TriggerUrl -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 60
    } catch {
        Write-Host "ERROR    $Repo  build not scheduled: $($_.Exception.Message)"
        return $false
    }
    # ok = true with created = false means that a build of this IG is already running or queued.
    $accepted = $false
    foreach ($field in 'created', 'ok') {
        if ($response -and $response.PSObject.Properties[$field] -and $response.$field -eq $true) { $accepted = $true }
    }
    if (-not $accepted) {
        Write-Host "ERROR    $Repo  build not scheduled: $($response | ConvertTo-Json -Compress)"
        return $false
    }
    Write-Host "STARTED  $Repo"
    return $true
}

$all = $false
$selected = @()
foreach ($name in @($Ig | Where-Object { $_ })) {
    if ($name -eq 'all') { $all = $true; continue }
    if ($name -eq 'eu') { $name = 'ig-eu-ehds' }
    $match = @($Stages | ForEach-Object { $_ } | Where-Object { $_ -eq $name -or $_ -eq "ig-lt-$name" })
    if ($match.Count -eq 0) { Write-Host "Unknown IG: $name"; exit 2 }
    $selected += $match[0]
}
if ($selected.Count -eq 0) {
    if (-not $all -and -not $Status) {
        Write-Host 'Usage: .\_rebuild_ci.ps1 -Status [ig ...] | [-NoWait] all | [-NoWait] ig ...'
        exit 2
    }
    $all = $true
}

$failures = 0
foreach ($stage in $Stages) {
    $pending = @()
    $latest = ''
    foreach ($repo in $stage) {
        if (-not $all -and $selected -notcontains $repo) { continue }
        try {
            $before = Get-BuildState $repo
        } catch {
            Write-Host "ERROR    $repo  cannot read the build state: $($_.Exception.Message)"
            $failures++
            continue
        }
        if ($Status) {
            if (-not (Show-BuildState $before)) { $failures++ }
        } elseif (Start-Build $repo) {
            $pending += $before
        } else {
            $failures++
        }
    }
    if ($Status -or $NoWait) { continue }

    # A build is finished when its result or its failure log on the server changes.
    $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
    while ($true) {
        if ($pending.Count -eq 0) {
            if ($failures -gt 0 -or -not $latest) { break }
            try { $indexAt = Get-Modified $IndexUrl } catch { $indexAt = '' }
            if ([string]::CompareOrdinal($indexAt, $latest) -gt 0) { break }
        }
        if ((Get-Date) -ge $deadline) {
            foreach ($item in $pending) { Write-Host "TIMEOUT  $($item.Repo)  no result after $TimeoutMinutes minutes. It may still be running: check later with -Status" }
            if ($pending.Count -eq 0) { Write-Host "TIMEOUT  the package index was not updated after $TimeoutMinutes minutes" }
            $failures++
            break
        }
        Start-Sleep -Seconds $PollSeconds
        $left = @()
        foreach ($item in $pending) {
            try { $now = Get-BuildState $item.Repo } catch { $left += $item; continue }
            if ($now.OkAt -eq $item.OkAt -and $now.FailedAt -eq $item.FailedAt) {
                $left += $item
            } else {
                if (-not (Show-BuildState $now)) { $failures++ }
                if ([string]::CompareOrdinal($now.OkAt, $latest) -gt 0) { $latest = $now.OkAt }
            }
        }
        $pending = $left
    }

    if ($failures -gt 0) {
        Write-Host 'Stopped: later IGs depend on this stage. Fix the errors above and run again.'
        exit 1
    }
}
if ($failures -gt 0) { exit 1 }
exit 0
