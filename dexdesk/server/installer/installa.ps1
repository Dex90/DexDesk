# DexDesk Server - installazione sul mini PC Windows (sempre acceso)
$ErrorActionPreference = 'Stop'
$Domain  = 'dex90desk.dpdns.org'
$Dir     = 'C:\DexDeskServer'
$Src     = $PSScriptRoot
$Task    = 'DexDesk Server'
$Tunnel  = 'dexdesk'
$Host.UI.RawUI.WindowTitle = 'DexDesk Server - installazione'

function Passo($n, $t) { Write-Host ""; Write-Host " [$n/6] $t" -ForegroundColor Green }
function Ok($t)        { Write-Host "       OK  $t" -ForegroundColor DarkGreen }
function Info($t)      { Write-Host "       $t" -ForegroundColor Gray }
# cloudflared scrive i messaggi su stderr: non devono fermare lo script
function Cf { $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  & $script:cf @args 2>&1 | ForEach-Object { Write-Host "       $_" -ForegroundColor DarkGray }
  $ErrorActionPreference = $old }
function CfJson { $old = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  $out = & $script:cf @args 2>$null; $ErrorActionPreference = $old
  if ($out) { foreach ($x in (($out -join "`n") | ConvertFrom-Json)) { $x } } }
function SaveJson($obj, $path) { [IO.File]::WriteAllText($path, ($obj | ConvertTo-Json -Depth 4), (New-Object Text.UTF8Encoding $false)) }

Clear-Host
Write-Host ""
Write-Host "  ============================================" -ForegroundColor Green
Write-Host "        DexDesk Server  -  dex90desk.dpdns.org" -ForegroundColor Green
Write-Host "  ============================================" -ForegroundColor Green

try {
  Passo 1 'Copio i file in C:\DexDeskServer'
  if (Get-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue) {
    Stop-ScheduledTask -TaskName $Task -ErrorAction SilentlyContinue
    Get-Process dexserver, hbbs, hbbr, cloudflared -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep 2
  }
  New-Item -ItemType Directory -Force -Path $Dir, "$Dir\logs" | Out-Null
  foreach ($f in 'dexserver.exe','hbbs.exe','hbbr.exe','id_ed25519','id_ed25519.pub') {
    Copy-Item (Join-Path $Src $f) $Dir -Force
  }
  # le chiavi le legge solo il sistema e gli amministratori
  Get-ChildItem $Dir -File | Unblock-File
  icacls "$Dir\id_ed25519" /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F' | Out-Null
  Ok 'file copiati'

  Passo 2 'Scarico Cloudflare (cloudflared)'
  $script:cf = "$Dir\cloudflared.exe"; $cf = $script:cf
  if (-not (Test-Path $cf)) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest 'https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-windows-amd64.exe' -OutFile $cf -UseBasicParsing
  }
  Ok 'cloudflared pronto'

  Passo 3 'Collego il tunnel Cloudflare (si apre il browser: premi "Autorizza")'
  $cfHome = Join-Path $env:USERPROFILE '.cloudflared'
  if (-not (Test-Path "$cfHome\cert.pem")) {
    Info 'Nella pagina che si apre scegli  dex90desk.dpdns.org  e premi Authorize.'
    Cf tunnel login
  }
  if (-not (Test-Path "$cfHome\cert.pem")) { throw 'Autorizzazione Cloudflare non completata.' }
  Copy-Item "$cfHome\cert.pem" $Dir -Force
  $env:TUNNEL_ORIGIN_CERT = "$Dir\cert.pem"
  function FindTunnel { CfJson tunnel list --output json | Where-Object { $_.name -eq $Tunnel } | Select-Object -First 1 }
  function FindCreds($id) { foreach ($d in $Dir, $cfHome) { if (Test-Path "$d\$id.json") { return "$d\$id.json" } } }
  $t = FindTunnel
  if ($t -and -not (Test-Path "$Dir\tunnel.json") -and -not (FindCreds $t.id)) {
    Info 'Il tunnel esiste ma manca la sua chiave: lo ricreo.'
    Cf tunnel delete -f $Tunnel
    $t = $null
  }
  if (-not $t) { Cf tunnel create $Tunnel; $t = FindTunnel }
  if (-not $t) { throw 'Non riesco a creare il tunnel.' }
  $id = $t.id
  $creds = FindCreds $id
  if ($creds -and ($creds -ne "$Dir\tunnel.json")) { Copy-Item $creds "$Dir\tunnel.json" -Force }
  if (-not (Test-Path "$Dir\tunnel.json")) { throw "Manca il file del tunnel $id.json" }
  Cf tunnel route dns --overwrite-dns $Tunnel $Domain
  @"
tunnel: $id
credentials-file: $Dir\tunnel.json
ingress:
  - hostname: $Domain
    service: http://127.0.0.1:8080
  - service: http_status:404
"@ | Set-Content -Encoding ASCII "$Dir\config.yml"
  Ok "tunnel collegato a https://$Domain"

  Passo 4 'Configuro DexDesk Server e Accendi'
  $cfgFile = "$Dir\dexserver.json"
  if (Test-Path $cfgFile) { $cfg = Get-Content $cfgFile -Raw | ConvertFrom-Json }
  else {
    $bytes = New-Object byte[] 16; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    $cfg = [pscustomobject]@{ listen='127.0.0.1:8080'; token=(-join ($bytes | ForEach-Object { $_.ToString('x2') })); pcs=@(); domain=$Domain; supervise=$true }
  }
  foreach ($kv in @{ listen='127.0.0.1:8080'; domain=$Domain; supervise=$true }.GetEnumerator()) {
    $cfg | Add-Member -NotePropertyName $kv.Key -NotePropertyValue $kv.Value -Force }
  if (-not $cfg.pcs) { $cfg | Add-Member -NotePropertyName pcs -NotePropertyValue @() -Force }
  Info 'Vuoi registrare il PC da accendere a distanza? (puoi farlo anche dopo)'
  $pid2 = Read-Host '       ID DexDesk del PC (invio per saltare)'
  if ($pid2) {
    $name = Read-Host '       Nome (es. PC Grande)'
    $mac  = Read-Host '       Indirizzo MAC (es. AA-BB-CC-DD-EE-FF)'
    $pcs = @($cfg.pcs | Where-Object { $_.id -ne $pid2 }) + [pscustomobject]@{ id=$pid2; name=$name; mac=$mac }
    $cfg | Add-Member -NotePropertyName pcs -NotePropertyValue $pcs -Force
  }
  SaveJson $cfg $cfgFile
  icacls $cfgFile /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F' | Out-Null
  Ok 'configurazione salvata'

  Passo 5 'Apro le porte per la rete di casa e avvio automatico'
  Remove-NetFirewallRule -DisplayName 'DexDesk Server*' -ErrorAction SilentlyContinue
  New-NetFirewallRule -DisplayName 'DexDesk Server TCP' -Direction Inbound -Protocol TCP -LocalPort 21115-21119 -Action Allow -Profile Private | Out-Null
  New-NetFirewallRule -DisplayName 'DexDesk Server UDP' -Direction Inbound -Protocol UDP -LocalPort 21116 -Action Allow -Profile Private | Out-Null
  $act  = New-ScheduledTaskAction -Execute "$Dir\dexserver.exe" -WorkingDirectory $Dir
  $trg  = New-ScheduledTaskTrigger -AtStartup
  $set  = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1)
  $prn  = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
  Register-ScheduledTask -TaskName $Task -Action $act -Trigger $trg -Settings $set -Principal $prn -Force | Out-Null
  Start-ScheduledTask -TaskName $Task
  Ok 'parte da solo a ogni accensione del mini PC'

  Passo 6 'Controllo che funzioni'
  $ok = $false
  for ($i = 0; $i -lt 20 -and -not $ok; $i++) {
    Start-Sleep 3
    try { $r = Invoke-WebRequest "https://$Domain/health" -UseBasicParsing -TimeoutSec 5; $ok = ($r.Content -eq 'ok') } catch {}
  }
  $desk = [Environment]::GetFolderPath('Desktop')
  "DexDesk - codice Accendi: $($cfg.token)`r`nIndirizzo: https://$Domain" | Set-Content "$desk\DexDesk - codice Accendi.txt"
  Write-Host ""
  if ($ok) { Write-Host "  TUTTO PRONTO!  https://$Domain risponde." -ForegroundColor Green }
  else     { Write-Host "  Installato. Cloudflare puo' metterci qualche minuto ad attivare l'indirizzo." -ForegroundColor Yellow }
  Write-Host "  Codice Accendi: $($cfg.token)" -ForegroundColor White
  Write-Host "  (salvato anche sul Desktop in 'DexDesk - codice Accendi.txt')" -ForegroundColor Gray
}
catch {
  Write-Host ""
  Write-Host "  ERRORE: $($_.Exception.Message)" -ForegroundColor Red
  Write-Host "  Fai uno screenshot e mandalo a Claude." -ForegroundColor Red
}
