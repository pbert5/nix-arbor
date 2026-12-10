# Installs a separate MSYS2 SSH client and generates a local, passphrase-protected key.
# No private key leaves this computer; this script does not modify any server grants.
$ErrorActionPreference='Stop'
if ($env:COMPUTERNAME -ine 'toptoodle') { throw 'Run this on Laptop Toodle (toptoodle).' }
$root=Join-Path $env:LOCALAPPDATA 'arbor-ssh'
$bin=Join-Path $root 'msys64\usr\bin'
if (!(Test-Path -LiteralPath "$bin/bash.exe")) {
    if (Test-Path -LiteralPath (Join-Path $root 'msys64')) { throw 'Partial MSYS2 installation found; inspect it before retrying.' }
    New-Item -ItemType Directory -Path $root -Force | Out-Null
    $archive=Join-Path $root 'msys2-base-20260927.tar.zst'
    Invoke-WebRequest -UseBasicParsing -Uri 'https://github.com/msys2/msys2-installer/releases/download/2026-09-27/msys2-base-x86_64-20260927.tar.zst' -OutFile $archive
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $archive).Hash -ne '8a2095647afbf799d113d0cae35f7544589d059819042635504e75bd2179bd02') { throw 'MSYS2 archive did not match its pinned SHA-256.' }
    & tar.exe -xf $archive -C $root
    if ($LASTEXITCODE -or !(Test-Path -LiteralPath "$bin/bash.exe")) { throw 'MSYS2 archive extraction failed.' }
    Remove-Item -LiteralPath $archive
}
for ($attempt=0; $attempt -lt 3; $attempt++) {
    if (Test-Path -LiteralPath "$bin/ssh.exe") {
        $types=@(& "$bin/ssh.exe" -Q key)
        if ($LASTEXITCODE -eq 0 -and $types -contains 'ssh-mldsa44-ed25519') { break }
    }
    if ($attempt -eq 0) { & "$bin/bash.exe" --login -c 'pacman -Syu --noconfirm' }
    else { & "$bin/bash.exe" --login -c 'pacman -Syu --noconfirm openssh' }
}
$types=@(& "$bin/ssh.exe" -Q key)
if ($LASTEXITCODE -or $types -notcontains 'ssh-mldsa44-ed25519') { throw 'The installed client does not support ML-DSA/Ed25519.' }
& "$bin/ssh.exe" -V
$keydir=Join-Path $HOME '.ssh\arbor-pq'
$sid=[System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
function Assert-PrivateAcl([string]$Path) {
    foreach ($entry in (Get-Acl -LiteralPath $Path).Access) {
        $who=$entry.IdentityReference.Translate([System.Security.Principal.SecurityIdentifier]).Value
        if ($entry.AccessControlType -eq 'Allow' -and $who -notin @($sid,'S-1-5-18')) { throw "Unexpected access to $Path" }
    }
}
if (!(Test-Path -LiteralPath $keydir)) {
    New-Item -ItemType Directory -Path $keydir -Force | Out-Null
    & icacls.exe $keydir /inheritance:r /grant:r "*$($sid):(OI)(CI)F" '*S-1-5-18:(OI)(CI)F' | Out-Null
    if ($LASTEXITCODE) { throw 'Could not restrict the key directory permissions.' }
}
if ((Get-Item -LiteralPath $keydir -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Refusing a linked key directory.' }
if (!(Get-Acl -LiteralPath $keydir).AreAccessRulesProtected) { throw 'Unexpected inherited key directory permissions.' }
Assert-PrivateAcl $keydir
$key=Join-Path $keydir 'id_mldsa44_ed25519_arbor'
$pub="$key.pub"
foreach ($f in @($key,$pub)) {
    if ((Test-Path -LiteralPath $f) -and (Get-Item -LiteralPath $f -Force).LinkType) { throw 'Refusing a linked key file.' }
}
if (!(Test-Path -LiteralPath $key) -and !(Test-Path -LiteralPath $pub)) {
    Write-Host 'Choose a nonempty passphrase here. Do not send it to anyone.'
    $keyPosix=& "$bin/cygpath.exe" -u $key
    & "$bin/ssh-keygen.exe" -t mldsa44-ed25519 -a 64 -C 'laptoptoodle-arbor-pq' -f $keyPosix
    if ($LASTEXITCODE) { throw 'Key generation failed or was canceled.' }
}
if (!(Test-Path -LiteralPath $key) -or !(Test-Path -LiteralPath $pub)) { throw 'Keypair is incomplete; refusing to overwrite anything.' }
Assert-PrivateAcl $key
if ((Get-Content -LiteralPath $pub -Raw).Trim() -cnotmatch '^ssh-mldsa44-ed25519 [A-Za-z0-9+/=]+ laptoptoodle-arbor-pq$') { throw 'Unexpected public key format.' }
$pubPosix=& "$bin/cygpath.exe" -u $pub
& "$bin/ssh-keygen.exe" -lf $pubPosix
if ($LASTEXITCODE) { throw 'Could not validate the public key.' }
Write-Host "Share only this public file: $pub"
