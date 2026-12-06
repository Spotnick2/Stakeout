<#
    deploy.ps1 - Deploy Stakeout into the WoW: Forever AddOns folder.

    The repo keeps `## Version: @project-version@` because the CurseForge/BigWigs
    packager substitutes it at release time. The client would display that literal
    string, so the deployed copy gets `## Version: dev` instead. The repo copy is
    never modified.

    Usage:
        pwsh Tools/deploy.ps1               # Stakeout and its LibGlass, at the .pkgmeta pin
        pwsh Tools/deploy.ps1 -Probe        # ...and StakeoutProbe
        pwsh Tools/deploy.ps1 -ProbeOnly    # just StakeoutProbe
        pwsh Tools/deploy.ps1 -SiblingLibs  # with ..\LibGlass as it is, to try local library work
        pwsh Tools/deploy.ps1 -AddOnsPath "D:\...\_forever_\Interface\AddOns"

    StakeoutProbe is a ForeverProbe module: -Probe and -ProbeOnly hand it to the
    ForeverProbe checkout's deploy.ps1 -Module ($env:FOREVERPROBE, else
    ..\ForeverProbe), which deploys the host, checks the module (its TOC's
    dependency, its listed files, luac -p), lints its globals and copies it (#100).

    The glass look is the embedded LibGlass-1.0 (#28). The packager fetches it
    into Libs\LibGlass-1.0 (.pkgmeta externals); for a dev copy this script
    hands that job to the LibGlass checkout's own deploy.ps1, which checks the
    checkout, copies only the shipped files and prints its commit.

    Which checkout (#105): LibGlass at its .pkgmeta pin, what the release ships.
    The shared Use-LibAt.ps1 -Pin -KeepSet makes a clean cached copy at the pin
    (References\Tools; wow-dev-tools#79, #131) and prints its commit; with
    -PassThru it returns the path and sets nothing in the session. A variable
    already set wins ($env:LIBGLASS), so Use-LibAt.ps1 -Lib LibGlass -PR <n>
    -Deploy deploys that pull request. If the pin can't be resolved (no network
    for a pin not cached yet), nothing is deployed: never a silent sibling.
    -SiblingLibs skips the pin: LibGlass is then $env:LIBGLASS, else the sibling
    checkout ..\LibGlass, on whatever branch it is.
#>

param(
    [string]$AddOnsPath = "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns",
    [switch]$Probe,
    [switch]$ProbeOnly,
    [switch]$SiblingLibs
)

$ErrorActionPreference = "Stop"

# Repo root = parent of this script's folder.
$RepoRoot = Split-Path -Parent $PSScriptRoot

if (-not (Test-Path $AddOnsPath)) {
    Write-Error "AddOns path not found: $AddOnsPath"
    exit 1
}

function Copy-AddonFile {
    param([string]$Source, [string]$Destination)

    if ($Source -like "*.toc") {
        # Substitute the packager token so the client shows something sane.
        (Get-Content -LiteralPath $Source -Raw) `
            -replace '## Version: @project-version@', '## Version: dev' |
            Set-Content -LiteralPath $Destination -NoNewline
    } else {
        Copy-Item -LiteralPath $Source -Destination $Destination -Force
    }
}

function Deploy-Folder {
    param([string]$Name, [string]$Source, [string[]]$Files)

    $dest = Join-Path $AddOnsPath $Name
    Write-Host "Deploying $Name -> $dest" -ForegroundColor Cyan
    if (-not (Test-Path $dest)) { New-Item -ItemType Directory -Path $dest | Out-Null }

    foreach ($f in $Files) {
        Copy-AddonFile -Source (Join-Path $Source $f) -Destination (Join-Path $dest $f)
        Write-Host "  $f"
    }

    # Purge files that no longer exist in the repo, which the client would
    # otherwise still find.
    Get-ChildItem -LiteralPath $dest -File | Where-Object { $Files -notcontains $_.Name } |
        ForEach-Object {
            Write-Host "  removing stale $($_.Name)" -ForegroundColor DarkYellow
            Remove-Item -LiteralPath $_.FullName -Force
        }
}

function Get-TocFiles {
    param([string]$Folder)
    return @(Get-ChildItem -LiteralPath $Folder -File |
        Where-Object { $_.Extension -in ".toc", ".lua" } |
        Select-Object -ExpandProperty Name)
}

# A manifest for another client would load against the wrong API here.
if ((Get-Content -LiteralPath (Join-Path $RepoRoot "Stakeout.toc") -Raw) -notmatch '(?m)^## Interface: 16001\s*$') {
    Write-Error "Stakeout.toc is not '## Interface: 16001'; this script deploys to WoW: Forever."
    exit 1
}
$ForeverProbe = if ($env:FOREVERPROBE) { $env:FOREVERPROBE } else { Join-Path (Split-Path -Parent $RepoRoot) "ForeverProbe" }

# LibGlass at its .pkgmeta pin (#105), before any library path is read; only
# -SiblingLibs reads the sibling checkout. A probe-only deploy reads none.
$LibGlass = $null
if (-not $ProbeOnly) {
    if ($SiblingLibs) {
        $LibGlass = if ($env:LIBGLASS) { $env:LIBGLASS } else { Join-Path (Split-Path -Parent $RepoRoot) "LibGlass" }
    } else {
        $useLibAt = "C:\Projects\WoW\References\Tools\Use-LibAt.ps1"
        Write-Host "Libraries at their .pkgmeta pins (-SiblingLibs for the sibling checkout):" -ForegroundColor Cyan
        $libs = $null
        try {
            $global:LASTEXITCODE = 0
            $libs = & $useLibAt -Repo $RepoRoot -Pin -KeepSet -PassThru |
                Where-Object { $_ -is [Collections.IDictionary] } | Select-Object -Last 1
            if ($LASTEXITCODE -ne 0) { $libs = $null }
        } catch {
            Write-Host $_.Exception.Message -ForegroundColor Red
        }
        if (-not ($libs -and $libs["LIBGLASS"])) {
            Write-Error "the LibGlass pin could not be resolved by $useLibAt; nothing was deployed (-SiblingLibs deploys the sibling checkout)"
            exit 1
        }
        $LibGlass = $libs["LIBGLASS"]
    }
}

# The tag .pkgmeta pins is what the packager will ship. A dev checkout
# elsewhere is legitimate (trying a library change before a pin bump), but an
# in-game check then tests something the release won't carry: say so.
function Test-LibGlassPin {
    $pin = (Get-Content -LiteralPath (Join-Path $RepoRoot ".pkgmeta")) |
        Where-Object { $_ -match '^\s+(commit|tag):\s*(\S+)\s*$' } | ForEach-Object { $Matches[2] } | Select-Object -First 1
    if (-not $pin) { Write-Host "  (no LibGlass pin found in .pkgmeta)" -ForegroundColor Yellow; return }
    $want = $null; $head = $null; $dirty = $null
    try {
        $want = (git -C $LibGlass rev-parse --verify --quiet "$pin^{commit}" 2>$null)
        $head = (git -C $LibGlass rev-parse HEAD 2>$null)
        $dirty = (git -C $LibGlass status --porcelain 2>$null)
    } catch { }
    if (-not $want -or $want -ne $head -or $dirty) {
        Write-Host "  WARNING: the LibGlass checkout is not at the .pkgmeta pin ($pin)$(if ($dirty) { ', or has uncommitted changes' }):" -ForegroundColor Yellow
        Write-Host "  this deploy tests a library the release won't ship." -ForegroundColor Yellow
    }
}

function Deploy-Addon {
    if (-not (Test-Path -LiteralPath (Join-Path $LibGlass "Tools\deploy.ps1"))) {
        Write-Error "LibGlass checkout not found at $LibGlass (clone github.com/Spotnick2/LibGlass there, or set `$env:LIBGLASS)"
        exit 1
    }
    Test-LibGlassPin
    # The library first: its deploy checks the checkout and may refuse, and a
    # refusal must leave the deployed addon as it was (a TOC naming a library
    # that never arrived would load without it).
    & pwsh -NoProfile -File (Join-Path $LibGlass "Tools\deploy.ps1") -Addon Stakeout -AddOnsPath $AddOnsPath
    if ($LASTEXITCODE -ne 0) { Write-Error "LibGlass deploy refused; Stakeout was not touched"; exit 1 }
    Deploy-Folder "Stakeout" $RepoRoot (Get-TocFiles $RepoRoot)
    # The alert sounds (#94's PR): Media\*.ogg, which the code plays by path.
    $media = Join-Path $RepoRoot "Media"
    Deploy-Folder "Stakeout\Media" $media @(Get-ChildItem -LiteralPath $media -File -Filter *.ogg |
        Select-Object -ExpandProperty Name)
}

# The ForeverProbe checkout's deploy.ps1, checked before anything is deployed.
# It must declare -Module (ForeverProbe#47): an older one takes -Module and its
# path as unbound arguments, deploys only the host and exits 0, which would
# leave the probe missing or stale under a "Done" (Codex on #108).
function Get-ForeverProbeDeploy {
    $script = Join-Path $ForeverProbe "Tools\deploy.ps1"
    if (-not (Test-Path -LiteralPath $script)) {
        Write-Error "ForeverProbe checkout not found at $ForeverProbe (clone github.com/Spotnick2/ForeverProbe there, or set `$env:FOREVERPROBE)"
        exit 1
    }
    $params = $null
    try { $params = (Get-Command -Name $script -ErrorAction Stop).Parameters } catch { }
    if (-not ($params -and $params.ContainsKey("Module"))) {
        Write-Error "$script has no -Module (ForeverProbe#47): update the ForeverProbe checkout (git -C $ForeverProbe pull), nothing was deployed"
        exit 1
    }
    return $script
}

function Deploy-Probe([string]$script) {
    # The host first: StakeoutProbe has ## Dependencies: ForeverProbe, so
    # without it the client loads no StakeoutProbe at all. ForeverProbe's
    # deploy does both, after checking the module (#100).
    & pwsh -NoProfile -File $script -AddOnsPath $AddOnsPath -Module (Join-Path $RepoRoot "Tools\StakeoutProbe")
    if ($LASTEXITCODE -ne 0) {
        # A refused module copies nothing, but a copy that fails partway can
        # leave the host or some probe files replaced: its output says which.
        Write-Error "the probe deploy failed (ForeverProbe's deploy.ps1 exit $LASTEXITCODE; its output is above)"
        exit 1
    }
}

$probeDeploy = if ($Probe -or $ProbeOnly) { Get-ForeverProbeDeploy } else { $null }
if (-not $ProbeOnly) { Deploy-Addon }
if ($probeDeploy) { Deploy-Probe $probeDeploy }

Write-Host ""
Write-Host "Done. In game:  /console scriptErrors 1  then  /reload (a brand-new addon folder included)" -ForegroundColor Green
Write-Host "Check the AddOn list: enabled AND not flagged out of date." -ForegroundColor Green
if ($Probe -or $ProbeOnly) {
    Write-Host "The probe: /fp so for its commands, /fp steps for its procedures." -ForegroundColor Green
}
