[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$Listener
)
& (Join-Path $PSScriptRoot '../arbor-ygg.ps1') connect -Listener $Listener
