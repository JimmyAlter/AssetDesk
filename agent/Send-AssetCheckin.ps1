<#
.SYNOPSIS
    Collects this machine's hardware and OS inventory with CIM and sends it to
    AssetDesk (POST /api/assets/checkin).

.DESCRIPTION
    Reads hostname, serial, manufacturer and model, chassis type, OS, CPU, RAM,
    fixed disks, the user signed in at the console, and IPv4/MAC addresses.
    The server matches the machine by serial number (or by hostname when the
    serial is a vendor placeholder) and creates or updates the asset.

    Works on Windows PowerShell 5.1 and PowerShell 7. Needs no admin rights to
    read the inventory; run it as SYSTEM from a Scheduled Task (see
    Install-AssetCheckinTask.ps1) to have it report on its own.

.PARAMETER ApiUrl
    Base URL of the AssetDesk API, for example https://assetdesk-backend.onrender.com.

.PARAMETER Token
    The server's AGENT_TOKEN. If omitted, it is read from the ASSETDESK_AGENT_TOKEN
    environment variable or from -TokenFile.

.PARAMETER TokenFile
    File holding the token on its first line. Defaults to
    %ProgramData%\AssetDesk\agent-token.txt.

.PARAMETER Location
    Optional site name stored on the asset (for example "HQ").

.PARAMETER DryRun
    Print the JSON payload instead of sending it.

.EXAMPLE
    .\Send-AssetCheckin.ps1 -ApiUrl http://localhost:4000 -Token $env:AGENT_TOKEN -Location HQ

.EXAMPLE
    .\Send-AssetCheckin.ps1 -DryRun
#>
[CmdletBinding()]
param(
    [string]$ApiUrl = $env:ASSETDESK_API_URL,
    [string]$Token,
    [string]$TokenFile = (Join-Path $env:ProgramData 'AssetDesk\agent-token.txt'),
    [string]$Location,
    [int]$TimeoutSec = 60,
    [int]$Retries = 3,
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-ChassisType {
    param($Enclosure, $ComputerSystem)
    # Win32_SystemEnclosure.ChassisTypes, per the SMBIOS spec.
    $laptop = 8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32
    $server = 17, 23, 28
    $miniPc = 34, 35, 36
    $types = if ($Enclosure) { @($Enclosure.ChassisTypes) } else { @() }
    foreach ($type in $types) {
        if ($laptop -contains $type) { return 'Laptop' }
        if ($server -contains $type) { return 'Server' }
        if ($miniPc -contains $type) { return 'Mini PC' }
    }
    if ($ComputerSystem.PCSystemType -eq 2) { return 'Laptop' }
    if ($ComputerSystem.PCSystemType -in 4, 5, 7) { return 'Server' }
    return 'Desktop'
}

function Get-Inventory {
    $cs = Get-CimInstance -ClassName Win32_ComputerSystem
    $bios = Get-CimInstance -ClassName Win32_BIOS
    $os = Get-CimInstance -ClassName Win32_OperatingSystem
    $cpu = Get-CimInstance -ClassName Win32_Processor | Select-Object -First 1
    $enclosure = Get-CimInstance -ClassName Win32_SystemEnclosure | Select-Object -First 1

    $disks = @(
        Get-CimInstance -ClassName Win32_LogicalDisk -Filter 'DriveType = 3' |
            Where-Object { $_.Size } |
            ForEach-Object {
                [ordered]@{
                    name   = $_.DeviceID
                    sizeGb = [math]::Round($_.Size / 1GB, 1)
                    freeGb = [math]::Round($_.FreeSpace / 1GB, 1)
                }
            }
    )

    $adapters = @(
        Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -Filter 'IPEnabled = TRUE' |
            Where-Object { $_.MACAddress }
    )
    $ips = @(
        $adapters | ForEach-Object { $_.IPAddress } |
            Where-Object { $_ -match '^\d{1,3}(\.\d{1,3}){3}$' -and $_ -notlike '169.254.*' -and $_ -ne '127.0.0.1' } |
            Select-Object -Unique
    )
    $macs = @($adapters | ForEach-Object { $_.MACAddress -replace ':', '-' } | Select-Object -Unique)

    $payload = [ordered]@{
        hostname      = $env:COMPUTERNAME
        serial        = "$($bios.SerialNumber)".Trim()
        manufacturer  = "$($cs.Manufacturer)".Trim()
        model         = "$($cs.Model)".Trim()
        type          = Get-ChassisType -Enclosure $enclosure -ComputerSystem $cs
        os            = "$($os.Caption) $($os.Version)".Trim()
        cpu           = "$($cpu.Name)".Trim()
        ramGb         = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
        disks         = $disks
        # Whoever is signed in at the console. Empty when nobody is, or over RDP.
        loggedInUser  = if ($cs.UserName) { "$($cs.UserName)" } else { $null }
        ipAddresses   = $ips
        macAddresses  = $macs
    }
    if ($Location) { $payload.location = $Location }
    return $payload
}

function Resolve-Token {
    if ($Token) { return $Token }
    if ($env:ASSETDESK_AGENT_TOKEN) { return $env:ASSETDESK_AGENT_TOKEN }
    if (Test-Path -LiteralPath $TokenFile) {
        $line = Get-Content -LiteralPath $TokenFile -TotalCount 1
        if ($line) { return $line.Trim() }
    }
    throw "No agent token. Pass -Token, set ASSETDESK_AGENT_TOKEN or write it to $TokenFile."
}

$inventory = Get-Inventory
$json = $inventory | ConvertTo-Json -Depth 4 -Compress

if ($DryRun) {
    $inventory | ConvertTo-Json -Depth 4
    return
}

if (-not $ApiUrl) { throw 'No API URL. Pass -ApiUrl or set ASSETDESK_API_URL.' }
$uri = $ApiUrl.TrimEnd('/') + '/api/assets/checkin'
$headers = @{ 'X-Agent-Token' = (Resolve-Token) }

# Windows PowerShell 5.1 may default to TLS 1.0.
if ($PSVersionTable.PSVersion.Major -lt 6) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
}

# A sleeping Render instance takes ~20 s to boot; retry with a growing pause.
for ($attempt = 1; ; $attempt++) {
    try {
        $asset = Invoke-RestMethod -Method Post -Uri $uri -Headers $headers `
            -ContentType 'application/json; charset=utf-8' `
            -Body ([Text.Encoding]::UTF8.GetBytes($json)) -TimeoutSec $TimeoutSec
        Write-Output "Checked in $($inventory.hostname) as asset $($asset.tag) (id $($asset.id))."
        break
    } catch {
        $status = $null
        if ($_.Exception.PSObject.Properties['Response'] -and $_.Exception.Response) {
            $status = [int]$_.Exception.Response.StatusCode
        }
        # 4xx other than 429 won't fix itself: wrong token or a rejected payload.
        if ($status -and $status -ge 400 -and $status -lt 500 -and $status -ne 429) {
            $detail = if ($_.ErrorDetails) { $_.ErrorDetails.Message } else { $_.Exception.Message }
            throw "Check-in rejected with HTTP ${status}: $detail"
        }
        if ($attempt -ge $Retries) { throw }
        $wait = 10 * $attempt
        Write-Warning "Check-in attempt $attempt failed ($($_.Exception.Message)). Retrying in $wait s."
        Start-Sleep -Seconds $wait
    }
}
