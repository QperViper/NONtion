# NONtion v1.0.0
# Lo ejecuta NONtion.cmd (doble clic). La primera vez instala y configura; después muestra un menú corto.
#   NONtion.cmd            instalar (primera vez) o menú
#   NONtion.cmd -Abrir     abrir directo, sin menú
#   NONtion.cmd -Desinstalar   quitar accesos directos e inicio automático (no borra tus datos)
param([switch]$Abrir, [switch]$Desinstalar)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$Host.UI.RawUI.WindowTitle = 'NONtion'

$version = '1.0.0'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$runtime = Join-Path $root 'runtime'
$marker = Join-Path $runtime 'instalado.txt'
$minNode = [version]'22.12.0'
$tsx = './backend/node_modules/tsx/dist/loader.mjs'
$env:COREPACK_ENABLE_DOWNLOAD_PROMPT = '0'
Set-Location $root

# ── Utilidades de consola ──
function Titulo([string]$texto) { Write-Host ''; Write-Host "  $texto" -ForegroundColor Cyan; Write-Host ('  ' + ('─' * $texto.Length)) -ForegroundColor DarkCyan }
function Info([string]$texto) { Write-Host "  $texto" }
function Ok([string]$texto) { Write-Host "  ✓ $texto" -ForegroundColor Green }
function Aviso([string]$texto) { Write-Host "  ! $texto" -ForegroundColor Yellow }
function Preguntar([string]$texto, [string]$defecto) {
  $respuesta = Read-Host "  $texto [$defecto]"
  if ([string]::IsNullOrWhiteSpace($respuesta)) { return $defecto } else { return $respuesta.Trim() }
}
function SiNo([string]$texto, [bool]$defecto) {
  $marca = if ($defecto) { 'S/n' } else { 's/N' }
  while ($true) {
    $r = (Read-Host "  $texto ($marca)").Trim().ToLower()
    if (-not $r) { return $defecto }
    if ($r -in 's', 'si', 'sí', 'y', 'yes') { return $true }
    if ($r -in 'n', 'no') { return $false }
  }
}

# ── Node.js: el del sistema si sirve (22.12 o más nuevo); si no, uno portátil en runtime\node ──
function Version-De([string]$exe) {
  try { return [version]((& $exe -v).Trim().TrimStart('v')) } catch { return $null }
}
function Descargar-Node {
  Titulo 'Descargando Node.js portátil (solo esta vez, unos 30 MB)'
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
  $lanzamiento = Invoke-RestMethod 'https://nodejs.org/dist/index.json' -UseBasicParsing |
    Where-Object { $_.lts -and $_.version -like 'v24.*' } | Select-Object -First 1
  if (-not $lanzamiento) { throw 'No se encontró Node 24 en nodejs.org. Revisa tu conexión e inténtalo de nuevo.' }
  $nombre = "node-$($lanzamiento.version)-win-$arch"
  $base = "https://nodejs.org/dist/$($lanzamiento.version)"
  $zip = Join-Path $env:TEMP "$nombre.zip"
  Invoke-WebRequest "$base/$nombre.zip" -OutFile $zip -UseBasicParsing
  # Se compara con la huella oficial publicada por Node.js antes de usar el archivo.
  $sumas = (Invoke-WebRequest "$base/SHASUMS256.txt" -UseBasicParsing).Content -split "`n"
  $esperada = ($sumas | Where-Object { $_ -match "\s$([regex]::Escape($nombre)).zip\s*$" } | Select-Object -First 1) -replace '\s.*$', ''
  $real = (Get-FileHash $zip -Algorithm SHA256).Hash
  if (-not $esperada -or $real -ne $esperada.Trim().ToUpper()) {
    Remove-Item $zip -Force
    throw 'La descarga de Node.js no coincide con su huella oficial. Vuelve a abrir NONtion.cmd.'
  }
  New-Item -ItemType Directory -Force $runtime | Out-Null
  $temporal = Join-Path $runtime 'node-descarga'
  Remove-Item $temporal, (Join-Path $runtime 'node') -Recurse -Force -ErrorAction SilentlyContinue
  New-Item -ItemType Directory -Force $temporal | Out-Null
  if (Get-Command tar.exe -ErrorAction SilentlyContinue) { tar.exe -xf $zip -C $temporal } else { Expand-Archive $zip -DestinationPath $temporal -Force }
  Move-Item (Join-Path $temporal $nombre) (Join-Path $runtime 'node')
  Remove-Item $temporal, $zip -Recurse -Force
  Ok "Node $($lanzamiento.version) listo en runtime\node"
  return (Join-Path $runtime 'node\node.exe')
}
function Preparar-Node {
  $portatil = Join-Path $runtime 'node\node.exe'
  if (Test-Path $portatil) { return $portatil }
  $sistema = Get-Command node.exe -ErrorAction SilentlyContinue
  if ($sistema) {
    $v = Version-De $sistema.Source
    $conPnpm = (Get-Command pnpm -ErrorAction SilentlyContinue) -or (Test-Path (Join-Path (Split-Path $sistema.Source) 'corepack.cmd'))
    if ($v -and $v -ge $minNode -and $conPnpm) { return $sistema.Source }
  }
  return Descargar-Node
}
# pnpm llega con Node a través de corepack; se deja en runtime\bin para no tocar el sistema.
function Preparar-Pnpm([string]$node) {
  $bin = Join-Path $runtime 'bin'
  $env:Path = "$bin;$(Split-Path $node);$env:Path"
  if (Get-Command pnpm -ErrorAction SilentlyContinue) { return }
  New-Item -ItemType Directory -Force $bin | Out-Null
  & (Join-Path (Split-Path $node) 'corepack.cmd') enable --install-directory $bin pnpm
  if (-not (Get-Command pnpm -ErrorAction SilentlyContinue)) { throw 'No se pudo preparar pnpm.' }
}
function Instalar-Dependencias {
  foreach ($dir in @($root, (Join-Path $root 'backend'))) {
    # Se instala si falta node_modules o si pnpm-lock.yaml cambió después de la última instalación (una actualización).
    $instalado = Join-Path $dir 'node_modules\.modules.yaml'
    $lock = Join-Path $dir 'pnpm-lock.yaml'
    if ((Test-Path $instalado) -and (Get-Item $lock).LastWriteTime -le (Get-Item $instalado).LastWriteTime) { continue }
    $nombre = if ($dir -eq $root) { 'la interfaz' } else { 'el servidor local' }
    Titulo "Instalando las piezas de $nombre (solo esta vez)"
    Push-Location $dir
    try { & pnpm install --frozen-lockfile; if ($LASTEXITCODE) { throw "No se pudieron instalar las dependencias de $nombre. Revisa tu internet y vuelve a abrir NONtion.cmd." } }
    finally { Pop-Location }
  }
}
function Compilar {
  Titulo 'Preparando la interfaz (1 a 2 minutos la primera vez)'
  & $script:node 'node_modules/vite/bin/vite.js' build --logLevel warn
  if ($LASTEXITCODE) { throw 'La interfaz no compiló. Vuelve a abrir NONtion.cmd; si se repite, avísale al autor con lo que aparece arriba.' }
  Ok 'Interfaz lista.'
}

# ── Modo: solo local o con Supabase (cloud-setup.ts escribe backend\.env solo si la conexión funciona) ──
function Configuracion([string]$orden) {
  $salida = & $script:node --import $tsx 'backend/cloud-setup.ts' $orden
  return @{ ok = ($LASTEXITCODE -eq 0); texto = ($salida -join "`n").Trim() }
}
function Modo-Actual { return (Configuracion 'estado').texto }
function Elegir-Modo([bool]$preguntarSiempre) {
  $actual = Modo-Actual
  if (-not $preguntarSiempre -and $actual -like 'supabase *') { Ok "Modo Supabase ya configurado ($($actual.Substring(9)))."; return }
  Titulo '¿Dónde quieres guardar tus datos?'
  Info '[1] Solo en este equipo  (recomendado · sin cuentas, sin internet)'
  Info '[2] En este equipo y sincronizados con Supabase  (para usar NONtion en varios PC)'
  if ((Preguntar 'Elige 1 o 2' '1') -ne '2') {
    if ($actual -like 'supabase *') { Info (Configuracion 'local').texto } else { Ok 'Modo local.' }
    return
  }
  Info ''
  Info 'Necesitas un proyecto propio de Supabase (gratis): https://supabase.com'
  Info '  · Proyecto nuevo: en SQL Editor ejecuta en orden los archivos de backend\migrations (001 a 004).'
  Info '  · Los datos están en Project Settings → API (URL) y API Keys → Secret key (sb_secret_…).'
  Info '  · Si ya lo configuraste antes en este equipo, deja ambos en blanco para reutilizarlos.'
  while ($true) {
    $env:NONTION_SETUP_URL = (Read-Host '  URL del proyecto (https://xxxx.supabase.co)').Trim()
    $secreta = Read-Host '  Secret key (no se muestra al escribir)' -AsSecureString
    $puntero = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secreta)
    try { $env:NONTION_SETUP_KEY = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($puntero) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($puntero) }
    Info 'Probando la conexión…'
    $r = Configuracion 'conectar'
    Remove-Item Env:NONTION_SETUP_URL, Env:NONTION_SETUP_KEY -ErrorAction SilentlyContinue
    if ($r.ok) { Ok $r.texto; return }
    Aviso $r.texto
    if (-not (SiNo '¿Intentar de nuevo?' $true)) { Ok 'Queda en modo local. Puedes cambiarlo cuando quieras volviendo a abrir NONtion.cmd.'; return }
  }
}

# ── Accesos directos, inicio automático y tablet ──
$escritorio = [Environment]::GetFolderPath('Desktop')
$programas = [Environment]::GetFolderPath('Programs')
$inicio = [Environment]::GetFolderPath('Startup')
$todosLosAccesos = @((Join-Path $escritorio 'NONtion.lnk'), (Join-Path $programas 'NONtion.lnk'), (Join-Path $programas 'Detener NONtion.lnk'), (Join-Path $inicio 'NONtion.lnk'))
function Crear-Acceso([string]$ruta, [string]$argumentos, [string]$descripcion) {
  $acceso = (New-Object -ComObject WScript.Shell).CreateShortcut($ruta)
  $acceso.TargetPath = $script:node
  $acceso.Arguments = $argumentos
  $acceso.WorkingDirectory = $root
  $acceso.WindowStyle = 7
  $acceso.Description = $descripcion
  $icono = Join-Path $root 'scripts\nontion.ico'
  if (Test-Path $icono) { $acceso.IconLocation = "$icono,0" }
  $acceso.Save()
}
function Configurar-Accesos {
  Titulo 'Accesos directos'
  $lanzador = "`"$(Join-Path $root 'scripts\launch.mjs')`""
  if (SiNo '¿Crear NONtion en el Escritorio y en el menú Inicio?' $true) {
    Crear-Acceso (Join-Path $escritorio 'NONtion.lnk') $lanzador 'Abrir NONtion'
    Crear-Acceso (Join-Path $programas 'NONtion.lnk') $lanzador 'Abrir NONtion'
    Crear-Acceso (Join-Path $programas 'Detener NONtion.lnk') "`"$(Join-Path $root 'scripts\stop.mjs')`"" 'Detener el servidor local de NONtion'
    Ok 'Accesos creados.'
  }
  $auto = Join-Path $inicio 'NONtion.lnk'
  if (SiNo '¿Abrir NONtion solo al encender el PC?' $false) { Crear-Acceso $auto "$lanzador --startup" 'Iniciar NONtion al encender'; Ok 'Inicio automático activado.' }
  elseif (Test-Path $auto) { Remove-Item $auto; Ok 'Inicio automático desactivado.' }
}
function Configurar-Tablet {
  $adb = Join-Path $env:LOCALAPPDATA 'nontion\platform-tools\adb.exe'
  if ((Test-Path $adb) -or (Get-Command adb -ErrorAction SilentlyContinue)) { return }
  Titulo 'Tablet Android (opcional)'
  Info 'Permite usar la pizarra en una tablet Android conectada por USB.'
  Info 'Descarga adb, la herramienta oficial de Google (unos 15 MB).'
  if (-not (SiNo '¿Usarás una tablet Android por USB?' $false)) { return }
  try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $zip = Join-Path $env:TEMP 'nontion-platform-tools.zip'
    Invoke-WebRequest 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip' -OutFile $zip -UseBasicParsing
    $destino = Join-Path $env:LOCALAPPDATA 'nontion'
    New-Item -ItemType Directory -Force $destino | Out-Null
    Expand-Archive $zip -DestinationPath $destino -Force
    Remove-Item $zip -ErrorAction SilentlyContinue
    Ok 'adb instalado.'
  } catch { Aviso "No se pudo descargar adb: $($_.Exception.Message)" }
}

# ── Abrir / detener ──
function Detener { & $script:node (Join-Path $root 'scripts\stop.mjs') | Out-Null }
function Abrir-NONtion {
  Start-Process -FilePath $script:node -ArgumentList "`"$(Join-Path $root 'scripts\launch.mjs')`"" -WorkingDirectory $root -WindowStyle Minimized
  Ok 'Abriendo NONtion… (la ventana aparece en unos segundos)'
}

# ── Flujo principal ──
try {
  if ($Desinstalar) {
    foreach ($ruta in $todosLosAccesos) { if (Test-Path $ruta) { Remove-Item $ruta; Ok "Quitado: $ruta" } }
    Info 'Tus datos no se tocaron.'
    exit 0
  }
  $script:node = Preparar-Node
  Preparar-Pnpm $script:node
  $primeraVez = -not (Test-Path $marker)

  if ($primeraVez) {
    Write-Host ''
    Write-Host "  NONtion $version · instalación" -ForegroundColor Cyan
    Info 'Tu espacio personal para escribir, dibujar y organizarte. Todo queda en tu PC.'
    Instalar-Dependencias
    Elegir-Modo $false
    Configurar-Accesos
    Configurar-Tablet
    Titulo 'Fondo animado'
    Info 'El fondo "Vignette Bloom" usa una foto tuya: elígela en NONtion → Apariencia.'
    Compilar
    New-Item -ItemType Directory -Force $runtime | Out-Null
    Set-Content $marker "NONtion $version instalado el $(Get-Date -Format s)" -Encoding UTF8
    Titulo '¡Listo!'
    Info 'Para volver a abrir NONtion usa el acceso directo o este mismo NONtion.cmd.'
    Detener
    Abrir-NONtion
    Start-Sleep -Seconds 3
    exit 0
  }

  Instalar-Dependencias
  if ($Abrir) { Abrir-NONtion; exit 0 }

  while ($true) {
    $modo = Modo-Actual
    $textoModo = if ($modo -like 'supabase *') { "Supabase ($($modo.Substring(9)))" } else { 'Solo local' }
    Write-Host ''
    Write-Host "  NONtion $version · Modo: $textoModo" -ForegroundColor Cyan
    Info '[Enter] Abrir NONtion'
    Info '[2] Cambiar modo (local / Supabase)'
    if ($modo -like 'supabase *') { Info '[3] Sincronizar ahora con Supabase' }
    Info '[4] Accesos directos e inicio automático'
    Info '[5] Quitar accesos directos'
    Info '[6] Detener NONtion'
    Info '[0] Salir'
    switch (Preguntar 'Opción' 'Enter') {
      'Enter' { Abrir-NONtion; Start-Sleep -Seconds 2; exit 0 }
      '2' { Elegir-Modo $true; Detener; Ok 'Cambios aplicados: NONtion se reinicia al abrirlo.' }
      '3' { & $script:node --import $tsx 'backend/sync-cli.ts' }
      '4' { Configurar-Accesos }
      '5' { foreach ($ruta in $todosLosAccesos) { if (Test-Path $ruta) { Remove-Item $ruta; Ok "Quitado: $ruta" } } }
      '6' { Detener; Ok 'NONtion detenido.' }
      '0' { exit 0 }
      default { Aviso 'Opción no válida.' }
    }
  }
} catch {
  Write-Host ''
  Write-Host "  ✗ $($_.Exception.Message)" -ForegroundColor Red
  Info 'No se cambió nada de tus datos. Puedes volver a abrir NONtion.cmd.'
  exit 1
}
