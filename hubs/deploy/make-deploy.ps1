<#
.SYNOPSIS
    Makes the console script that deploys the app's hubs (see hubs/README.md).

.DESCRIPTION
    Packs the rating, rooms, room and ranked crates' sources and the manifest entries of their types
    into deploy.template.js, with a fresh 32-byte secret seed for each hub that draws random
    numbers. Writes hubs/deploy/out/deploy-<app id>.js, which git ignores: the seeds are secret.

.EXAMPLE
    .\hubs\deploy\make-deploy.ps1 -AppId 83702098168832
#>
param(
    [Parameter(Mandatory)] [string] $AppId
)

$ErrorActionPreference = 'Stop'
$hubs = Split-Path $PSScriptRoot -Parent

# A crate as execBuild takes it: its Cargo.toml and every file under src/.
function Get-Crate([string] $name) {
    $root = Join-Path $hubs $name
    $files = @(Get-Item (Join-Path $root 'Cargo.toml')) + @(Get-ChildItem (Join-Path $root 'src') -Recurse -File)
    @{
        name  = $name
        files = @($files | ForEach-Object {
            @{
                path    = [IO.Path]::GetRelativePath($root, $_.FullName).Replace('\', '/')
                content = Get-Content $_.FullName -Raw
            }
        })
    }
}

# 32 random bytes from the operating system's secure generator, as base64.
function New-Seed {
    [Convert]::ToBase64String([Security.Cryptography.RandomNumberGenerator]::GetBytes(32))
}

# The manifest entries of this repository's types. `calls` lists the types each may call;
# the platform refuses any other call, which is what keeps players out of `record`,
# `update` and the like. `scopes` lists the platform data a type may read: `rooms` reads
# players' gamertags for `find_player`.
$types = [ordered]@{
    rating = @{ kind = 'hub'; parent = 'world'; crate = 'rating'; client = $true }
    rooms  = @{ kind = 'hub'; parent = 'world'; crate = 'rooms'; client = $true; calls = @('room'); scopes = @('players.read'); seed_b64 = New-Seed }
    room   = @{ kind = 'hub'; parent = 'rooms'; crate = 'room'; client = $true; calls = @('rooms', 'rating'); seed_b64 = New-Seed }
    ranked = @{ kind = 'hub'; parent = 'world'; crate = 'ranked'; client = $true; calls = @('rating', 'rooms') }
}

$payload = @{
    crates = @('rating', 'rooms', 'room', 'ranked' | ForEach-Object { Get-Crate $_ })
    types  = $types
} | ConvertTo-Json -Depth 8 -Compress

$template = Get-Content (Join-Path $PSScriptRoot 'deploy.template.js') -Raw
$script = $template.Replace('__APP_ID__', $AppId).Replace('__HUBS__', $payload)

$out = Join-Path $PSScriptRoot 'out'
New-Item -ItemType Directory -Force $out | Out-Null
$path = Join-Path $out "deploy-$AppId.js"
Set-Content -Path $path -Value $script -Encoding utf8NoBOM
Write-Host "Wrote $path. Paste it into the DevTools console of a Studio page of the app."
