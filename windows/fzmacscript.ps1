<#
.SYNOPSIS
    Roda o pve-macos-legacy.sh num host Proxmox a partir do Windows.

.DESCRIPTION
    A VM sempre é criada no host Proxmox. Este launcher só copia o
    fzmacscript para lá (scp) e abre a sessão interativa (ssh -t), usando
    o cliente OpenSSH que já vem no Windows 10/11.

.PARAMETER ProxmoxHost
    IP, nome ou alias do ~/.ssh/config do host Proxmox.

.PARAMETER User
    Usuário SSH (padrão: root).

.PARAMETER KeyFile
    Chave privada SSH (opcional).

.PARAMETER Port
    Porta SSH (padrão: 22).

.EXAMPLE
    .\fzmacscript.ps1 -ProxmoxHost 192.168.0.24

.EXAMPLE
    .\fzmacscript.ps1 -ProxmoxHost pv01 -KeyFile $HOME\.ssh\pv01_ed25519
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$ProxmoxHost,
    [string]$User = 'root',
    [string]$KeyFile,
    [int]$Port = 22
)

$ErrorActionPreference = 'Stop'

foreach ($cmd in 'ssh', 'scp') {
    if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) {
        throw "Comando '$cmd' não encontrado. Instale o OpenSSH Client: Configurações > Aplicativos > Recursos opcionais."
    }
}

$root = Split-Path -Parent $PSScriptRoot
$remoteDir = '/root/fzmacscript'
$target = "$User@$ProxmoxHost"

$sshOpts = @('-p', "$Port")
$scpOpts = @('-P', "$Port", '-q')
if ($KeyFile) {
    $sshOpts += @('-i', $KeyFile)
    $scpOpts += @('-i', $KeyFile)
}

Write-Host "==> Copiando fzmacscript para ${target}:$remoteDir" -ForegroundColor Green
& ssh @sshOpts $target "mkdir -p $remoteDir/lib"
if ($LASTEXITCODE -ne 0) { throw "ssh falhou ($LASTEXITCODE)" }

& scp @scpOpts (Join-Path $root 'pve-macos-legacy.sh') (Join-Path $root 'urls.conf') "${target}:$remoteDir/"
if ($LASTEXITCODE -ne 0) { throw "scp do script falhou ($LASTEXITCODE)" }

$libs = Get-ChildItem -Path (Join-Path $root 'lib') -Filter '*.py' | ForEach-Object { $_.FullName }
& scp @scpOpts @libs "${target}:$remoteDir/lib/"
if ($LASTEXITCODE -ne 0) { throw "scp da lib falhou ($LASTEXITCODE)" }

Write-Host '==> Executando no Proxmox (interativo)' -ForegroundColor Green
# o Windows grava CRLF se o arquivo for editado no Notepad; normaliza antes de rodar
& ssh @sshOpts -t $target "sed -i 's/\r$//' $remoteDir/pve-macos-legacy.sh && chmod +x $remoteDir/pve-macos-legacy.sh && $remoteDir/pve-macos-legacy.sh"
exit $LASTEXITCODE
