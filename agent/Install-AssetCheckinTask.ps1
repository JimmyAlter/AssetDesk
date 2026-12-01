<#
.SYNOPSIS
    Registers a Scheduled Task that runs Send-AssetCheckin.ps1 as SYSTEM at
    startup and then every few hours.

.DESCRIPTION
    Copies the agent to %ProgramData%\AssetDesk, stores the token in
    agent-token.txt readable only by SYSTEM and Administrators, and registers
    the task "AssetDesk Check-in". Run it from an elevated PowerShell.
    Run it again to update the URL, token or schedule; -Uninstall removes it.

.EXAMPLE
    .\Install-AssetCheckinTask.ps1 -ApiUrl https://assetdesk-backend.onrender.com -Token <AGENT_TOKEN> -Location HQ

.EXAMPLE
    .\Install-AssetCheckinTask.ps1 -Uninstall
#>
[CmdletBinding(DefaultParameterSetName = 'Install')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Install')][string]$ApiUrl,
    [Parameter(Mandatory, ParameterSetName = 'Install')][string]$Token,
    [Parameter(ParameterSetName = 'Install')][string]$Location,
    [Parameter(ParameterSetName = 'Install')][ValidateRange(1, 24)][int]$EveryHours = 4,
    [Parameter(Mandatory, ParameterSetName = 'Uninstall')][switch]$Uninstall
)

#Requires -RunAsAdministrator
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$taskName = 'AssetDesk Check-in'
$dir = Join-Path $env:ProgramData 'AssetDesk'
$script = Join-Path $dir 'Send-AssetCheckin.ps1'
$tokenFile = Join-Path $dir 'agent-token.txt'

if ($Uninstall) {
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    Write-Output "Removed $taskName and $dir."
    return
}

New-Item -ItemType Directory -Path $dir -Force | Out-Null
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Send-AssetCheckin.ps1') -Destination $script -Force

# Token file: only SYSTEM and Administrators can read it.
Set-Content -LiteralPath $tokenFile -Value $Token -Encoding ASCII -NoNewline
$acl = New-Object Security.AccessControl.FileSecurity
$acl.SetAccessRuleProtection($true, $false)
foreach ($sid in 'S-1-5-18', 'S-1-5-32-544') {
    $identity = New-Object Security.Principal.SecurityIdentifier $sid
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule $identity, 'FullControl', 'Allow'))
}
Set-Acl -LiteralPath $tokenFile -AclObject $acl

$arguments = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$script`" -ApiUrl `"$ApiUrl`""
if ($Location) { $arguments += " -Location `"$Location`"" }

$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arguments
$atStartup = New-ScheduledTaskTrigger -AtStartup
$atStartup.Delay = 'PT2M'  # let the network come up first
$repeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(5) `
    -RepetitionInterval (New-TimeSpan -Hours $EveryHours)
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -RunOnlyIfNetworkAvailable `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 10) -MultipleInstances IgnoreNew

Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $atStartup, $repeat `
    -Principal $principal -Settings $settings -Force | Out-Null

Write-Output "Registered '$taskName': at startup and every $EveryHours h, as SYSTEM."
Write-Output "Run it now with: Start-ScheduledTask -TaskName '$taskName'"
