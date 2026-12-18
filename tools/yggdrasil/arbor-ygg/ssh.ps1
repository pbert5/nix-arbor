[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string]$Address,
    [Parameter(Mandatory)]
    [string]$User
)
& (Join-Path $PSScriptRoot '../arbor-ygg.ps1') ssh -Address $Address -User $User
