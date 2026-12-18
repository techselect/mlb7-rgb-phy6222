<#
.SYNOPSIS
    Windows wrapper that runs ./build.sh inside WSL (the arm-none-eabi build is a Linux toolchain).

.DESCRIPTION
    Converts the repo path and any Windows-style SDK path argument to WSL (/mnt/c/...) paths,
    then invokes build.sh in WSL. Flags (--copy-only, --strict, --help) pass straight through.
    Requires WSL with arm-none-eabi-gcc + make installed inside it. See docs/REQUIREMENTS.md.

.EXAMPLE
    .\build.ps1 "C:\path\to\SDK\projects\ble_peripheral\extBlePeripheral"

.EXAMPLE
    .\build.ps1 --copy-only "C:\path\to\SDK\projects\ble_peripheral\extBlePeripheral"

.EXAMPLE
    .\build.ps1 --help
#>
param([Parameter(ValueFromRemainingArguments = $true)] [string[]] $Rest)

$ErrorActionPreference = 'Stop'

if (-not (Get-Command wsl.exe -ErrorAction SilentlyContinue)) {
    Write-Error "WSL not found. Install it with 'wsl --install' (plus an arm-none-eabi toolchain inside WSL), or run build.sh directly on Linux/macOS. See docs/REQUIREMENTS.md."
    exit 1
}

# Convert a Windows path (C:\x\y or C:/x/y) to a WSL path (/mnt/c/x/y). Pure PowerShell so it
# doesn't depend on how wsl.exe mangles backslashed arguments.
function ConvertTo-WslPath([string]$p) {
    $p = $p -replace '\\', '/'
    if ($p -match '^([A-Za-z]):/(.*)$') {
        return '/mnt/' + $matches[1].ToLower() + '/' + $matches[2]
    }
    return $p
}

# Convert only args that look like Windows paths; leave flags (--copy-only, etc.) untouched.
function ConvertTo-WslArg([string]$a) {
    if ($a -match '^[A-Za-z]:[\\/]' -or $a -match '\\') { return ConvertTo-WslPath $a }
    return $a
}

$repoWsl = ConvertTo-WslPath $PSScriptRoot

$converted = @()
if ($Rest) { foreach ($a in $Rest) { $converted += (ConvertTo-WslArg $a) } }

# Single-quote each arg for bash, escaping embedded single quotes.
$bashArgs = ($converted | ForEach-Object { "'" + ($_ -replace "'", "'\''") + "'" }) -join ' '

$cmd = "cd '$repoWsl' && ./build.sh $bashArgs"
wsl.exe -e bash -lc $cmd
exit $LASTEXITCODE
