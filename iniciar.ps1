& {
    $ErrorActionPreference = 'Stop'

    function Invoke-Mantenimiento {
        param([int]$Opcion, [string]$Directorio)
        $ErrorActionPreference = 'Stop'
        $ProgressPreference = 'SilentlyContinue'
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $base = Split-Path (Split-Path $Directorio)
        $estado = [ordered]@{ Fallos = 0; Pendientes = 0; Reinicio = $false }
        $lineas = [Collections.Generic.List[string]]::new()
        $registro = Join-Path $Directorio 'resultado.txt'

        function Avance($mensaje) {
            Add-Content -LiteralPath $registro -Value "$tarea -> $mensaje" -Encoding UTF8
        }

        function Anotar($tarea, $nivel, $mensaje) {
            if ($nivel -eq 'ERROR') { $estado.Fallos++ }
            if ($nivel -eq 'PENDIENTE') { $estado.Pendientes++ }
            $linea = "[$nivel] $tarea - $mensaje"
            $lineas.Add($linea)
            Add-Content -LiteralPath $registro -Value $linea -Encoding UTF8
        }

        function Descargar($url, $nombre, $hash) {
            $ruta = Join-Path $Directorio $nombre
            Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $ruta
            if ((Get-FileHash -LiteralPath $ruta -Algorithm SHA256).Hash -ne $hash) {
                throw "La huella de $nombre no coincide con la version verificada. Revise la descarga oficial."
            }
            return $ruta
        }

        function Ejecutar($ruta, $argumentos) {
            $p = Start-Process -FilePath $ruta -WorkingDirectory (Split-Path $ruta) -ArgumentList $argumentos -PassThru -WindowStyle Hidden -Wait
            return $p.ExitCode
        }

        function Actualizar-HP {
            Avance 'paso 1/5 - Comprobando el equipo'
            $fabricante = (Get-CimInstance Win32_ComputerSystem).Manufacturer
            if ($fabricante -notmatch '^(HP\b|Hewlett[- ]Packard)') {
                Anotar 'HP Image Assistant' 'NO APLICA' "Fabricante del equipo: $fabricante."
                return
            }
            Avance 'paso 2/5 - Preparando HP Image Assistant'
            $destino = Join-Path $base 'HPIA-5.3.7'
            $hp = Join-Path $destino 'HPImageAssistant.exe'
            if (!(Test-Path -LiteralPath $hp)) {
                $paquete = Descargar 'https://hpia.hpcloud.hp.com/downloads/hpia/hp-hpia-5.3.7.exe' 'hp-hpia.exe' '00AE550F04F37F6E42C894EB118431D21F81ACCF08742C8C02244E758E908B15'
                $extraido = Join-Path $Directorio 'HPIA'
                $codigo = Ejecutar $paquete ('/s /e /f "{0}"' -f $extraido)
                $binario = Join-Path $extraido 'HPImageAssistant.exe'
                if ($codigo -notin 0,1168 -or !(Test-Path $binario) -or (Get-Item $binario).VersionInfo.FileVersion -ne '5.3.7.802') {
                    throw "Extraccion incompleta del paquete HP (codigo $codigo)."
                }
                Move-Item -LiteralPath $extraido -Destination $destino
            }
            Avance 'paso 3/5 - Preparando el informe'
            $informes = Join-Path $Directorio 'InformesHP'
            $null = New-Item -ItemType Directory -Path $informes
            Avance 'paso 4/5 - Analizando e instalando controladores'
            $codigo = Ejecutar $hp ('/Operation:Analyze /Category:Drivers /Selection:All /Action:Install /Silent /IgnoreGenericOsError /ReportFolder:"{0}"' -f $informes)
            switch ($codigo) {
                0    { Anotar 'HP Image Assistant' 'OK' 'Analisis e instalacion finalizados.' }
                256  { Anotar 'HP Image Assistant' 'OK' 'Controladores al dia segun HP.' }
                3010 { $estado.Reinicio = $true; Anotar 'HP Image Assistant' 'OK' 'Controladores instalados. Reinicio requerido.' }
                3011 { Anotar 'HP Image Assistant' 'PENDIENTE' "Hay paquetes de instalacion manual. Consulte $informes." }
                4096 { Anotar 'HP Image Assistant' 'NO APLICA' 'HP no admite esta plataforma.' }
                default { throw "HP devolvio el codigo $codigo. Consulte $informes." }
            }
        }

        function Actualizar-Windows {
            Avance 'paso 1/4 - Conectando con Windows Update'
            $sesion = New-Object -ComObject Microsoft.Update.Session
            $sesion.ClientApplicationID = 'AsistentePC'
            Avance 'paso 2/4 - Buscando actualizaciones'
            $busqueda = $sesion.CreateUpdateSearcher().Search("IsInstalled=0 and IsHidden=0 and IsAssigned=1")
            if ($busqueda.ResultCode -ne 2) {
                Anotar 'Windows Update' 'ERROR' "Busqueda incompleta (resultado $($busqueda.ResultCode)). Vuelva a ejecutar el menu."
            }
            if ($busqueda.Updates.Count -eq 0) {
                if ($busqueda.ResultCode -eq 2) { Anotar 'Windows Update' 'OK' 'Sin actualizaciones asignadas pendientes.' }
                return
            }
            for ($i = 0; $i -lt $busqueda.Updates.Count; $i++) {
                $u = $busqueda.Updates.Item($i)
                try {
                    $instalador = $sesion.CreateUpdateInstaller()
                    if ($instalador.RebootRequiredBeforeInstallation) {
                        $estado.Reinicio = $true
                        Anotar 'Windows Update' 'PENDIENTE' 'Windows exige reiniciar antes de continuar. Luego repita el menu.'
                        break
                    }
                    if ($u.InstallationBehavior.CanRequestUserInput) {
                        Anotar 'Windows Update' 'PENDIENTE' "Complete desde Configuracion > Windows Update: $($u.Title)."
                        continue
                    }
                    if (!$u.EulaAccepted) { $u.AcceptEula() }
                    $lista = New-Object -ComObject Microsoft.Update.UpdateColl
                    $null = $lista.Add($u)
                    if (!$u.IsDownloaded) {
                        $descarga = $sesion.CreateUpdateDownloader()
                        $descarga.Updates = $lista
                        Avance "paso 3/4 - Descargando $($i+1)/$($busqueda.Updates.Count): $($u.Title)"
                        $detalle = $descarga.Download().GetUpdateResult(0)
                        if ($detalle.ResultCode -ne 2) { throw ('Descarga: 0x{0:X8}' -f $detalle.HResult) }
                    }
                    $instalador.ForceQuiet = $true
                    $instalador.AllowSourcePrompts = $false
                    $instalador.Updates = $lista
                    Avance "paso 3/4 - Instalando $($i+1)/$($busqueda.Updates.Count): $($u.Title)"
                    $resultado = $instalador.Install()
                    $detalle = $resultado.GetUpdateResult(0)
                    if ($resultado.RebootRequired -or $detalle.RebootRequired) { $estado.Reinicio = $true }
                    if ($detalle.ResultCode -ne 2) { throw ('Instalacion: 0x{0:X8}' -f $detalle.HResult) }
                    Anotar 'Windows Update' 'OK' $u.Title
                } catch { Anotar 'Windows Update' 'ERROR' "$($u.Title) - $($_.Exception.Message)" }
            }
        }

        function Tiene-Anthro($nombre) {
            $claves = @('HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
                'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
                'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*')
            $patron = '^' + [regex]::Escape($nombre) + '(?:\s+(?:version\s+)?\d[\d.]*)?$'
            return [bool](Get-ItemProperty $claves -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -match $patron } | Select-Object -First 1)
        }

        function Instalar-Anthro($nombre, $url, $hash, $archivo) {
            Avance 'Comprobando instalacion y requisitos'
            if (Tiene-Anthro $nombre) { Anotar $nombre 'OK' 'Ya figura instalado.'; return }
            if ($requisito.Mensaje) { Anotar $nombre 'PENDIENTE' $requisito.Mensaje; return }
            if (!(Test-Path -LiteralPath "$env:windir\Microsoft.NET\Framework\v2.0.50727\mscorwks.dll")) {
                try {
                    if ([Environment]::OSVersion.Version.Build -ge 28000) { throw 'Use el instalador .NET Framework 3.5 de Microsoft para esta version de Windows.' }
                    $fx = Enable-WindowsOptionalFeature -Online -FeatureName NetFx3 -All -NoRestart -ErrorAction Stop
                    if ($fx.RestartNeeded) { $estado.Reinicio = $true; throw 'Reinicie el equipo para activar .NET Framework 3.5.' }
                    if (!(Test-Path -LiteralPath "$env:windir\Microsoft.NET\Framework\v2.0.50727\mscorwks.dll")) { throw 'Compruebe la activacion de .NET Framework 3.5.' }
                } catch {
                    $requisito.Mensaje = "Requisito .NET Framework 3.5: $($_.Exception.Message) Despues repita la opcion 2."
                    Anotar $nombre 'PENDIENTE' $requisito.Mensaje
                    return
                }
            }
            Avance 'Descargando y verificando el instalador'
            $zip = Descargar $url "$archivo.zip" $hash
            $carpeta = Join-Path $Directorio $nombre
            Expand-Archive -LiteralPath $zip -DestinationPath $carpeta
            Avance 'Instalando'
            $codigo = Ejecutar (Join-Path $carpeta $archivo) ('/SP- /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /RESTARTEXITCODE=3010 /LOG="{0}"' -f (Join-Path $Directorio "$nombre.log"))
            if ($codigo -eq 3010) { $estado.Reinicio = $true }
            if ($codigo -notin 0,3010) { throw "El instalador devolvio $codigo. Consulte $nombre.log." }
            if (!(Tiene-Anthro $nombre)) { throw "Instalacion sin confirmar en Windows. Consulte $nombre.log." }
            Anotar $nombre 'OK' 'Instalacion confirmada en Windows.'
        }

        $bloqueo = $null
        try {
            try { $bloqueo = [IO.File]::Open((Join-Path $base 'ejecucion.lock'), 'OpenOrCreate', 'ReadWrite', 'None') }
            catch [IO.IOException] { throw 'No se pudo tomar el bloqueo de ejecucion. Si ya hay una sesion en curso, espere su informe.' }
            $tareas = [ordered]@{'HP Image Assistant' = { Actualizar-HP }; 'Windows Update' = { Actualizar-Windows }}
            if ($Opcion -eq 2) {
                $requisito = @{Mensaje = ''}
                $tareas['WHO Anthro'] = { Instalar-Anthro 'WHO Anthro' 'https://cdn.who.int/media/docs/default-source/child-growth/child-growth-standards/software/who_anthro_setup.zip' 'E5DCBD4F11EBA3FD523D9A30C06F4CA69C25CE8865EB0E0D2A280197F1DC1B60' 'WHO_Anthro_setup.exe' }
                $tareas['WHO AnthroPlus'] = { Instalar-Anthro 'WHO AnthroPlus' 'https://cdn.who.int/media/docs/default-source/child-growth/growth-reference-5-19-years/who_anthroplus_setup.zip' 'CA716CBD3F427C1AB8405AD58135B5D4EDF791325D9AE8CDC24CB8ACCE2F1785' 'WHO_AnthroPlus_setup.exe' }
            }
            foreach ($tarea in $tareas.Keys) {
                $inicio = $lineas.Count
                try { & $tareas[$tarea] }
                catch { Anotar $tarea 'ERROR' $_.Exception.Message }
                $resultados = $lineas.GetRange($inicio, $lineas.Count - $inicio)
                if ($resultados -match '^\[ERROR\]') { Avance 'Finalizado con errores' }
                elseif ($resultados -match '^\[PENDIENTE\]') { Avance 'Requiere atencion' }
                elseif ($resultados -match '^\[NO APLICA\]') { Avance 'No aplica' }
                elseif ($tarea -eq 'HP Image Assistant') { Avance '5/5 completado' }
                elseif ($tarea -eq 'Windows Update') { Avance '4/4 completado' }
                else { Avance 'Completado' }
            }
            try { if ((New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired) { $estado.Reinicio = $true } }
            catch { Anotar 'Reinicio' 'PENDIENTE' 'Compruebe en Windows Update si hay un reinicio pendiente.' }
        } catch { Anotar 'AsistentePC' 'ERROR' $_.Exception.Message }
        finally { if ($bloqueo) { $bloqueo.Dispose() } }

        $titulo = if ($estado.Fallos) { 'Finalizado con errores' } elseif ($estado.Pendientes) { 'Finalizado con pasos pendientes' } else { 'Proceso completado' }
        $reinicio = if ($estado.Reinicio) { 'Nota: reinicie el equipo para aplicar las actualizaciones. Guarde su trabajo, reinicie y repita el menu para comprobar lo pendiente.' } else { 'Sin solicitud de reinicio detectada.' }
        $avisos = @($lineas | Where-Object { $_ -match '^\[(ERROR|PENDIENTE|NO APLICA)\]' } | Select-Object -First 3)
        $texto = (@("$titulo. Errores: $($estado.Fallos). Pasos pendientes: $($estado.Pendientes).", $reinicio) + $avisos + @("Informe: $registro")) -join [Environment]::NewLine
        Add-Content -LiteralPath $registro -Value $texto -Encoding UTF8
        $null = (New-Object -ComObject WScript.Shell).Popup($texto, 0, 'AsistentePC', $(if ($estado.Fallos -or $estado.Pendientes) { 48 } else { 64 }))
    }

    Write-Host '1 - HP Image Assistant + Windows Update'
    Write-Host '2 - HP Image Assistant + Windows Update + WHO Anthro + WHO AnthroPlus'
    Write-Host '0 - Salir'
    do { $opcion = Read-Host 'Seleccione 1, 2 o 0' } until ($opcion -in '0','1','2')
    if ($opcion -eq '0') { return }
    $identidad = [Security.Principal.WindowsIdentity]::GetCurrent()
    if (!([Security.Principal.WindowsPrincipal]::new($identidad)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        Write-Warning 'Abra PowerShell como administrador y vuelva a ejecutar el comando.'
        return
    }
    if (![Environment]::Is64BitProcess) { throw 'Abra PowerShell de 64 bits y vuelva a ejecutar el comando.' }
    $base = Join-Path $env:ProgramFiles 'AsistentePC'
    $directorio = Join-Path $base ('Informes\{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), [guid]::NewGuid().ToString('N').Substring(0,8))
    $null = New-Item -ItemType Directory -Path $directorio -Force
    $trabajo = Join-Path $directorio 'trabajo.ps1'
    $contenido = @(
        'param([int]$Opcion)'
        'function Invoke-Mantenimiento {'
        (Get-Item Function:\Invoke-Mantenimiento).Definition
        '}'
        'Invoke-Mantenimiento $Opcion $PSScriptRoot'
    )
    Set-Content -LiteralPath $trabajo -Value $contenido -Encoding UTF8
    $registro = Join-Path $directorio 'resultado.txt'
    Set-Content -LiteralPath $registro -Value "Opcion $opcion. Inicio: $(Get-Date -Format s)" -Encoding UTF8
    $motor = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $p = Start-Process $motor -ArgumentList ('-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "{0}" {1}' -f $trabajo,$opcion) -PassThru -WindowStyle Hidden -RedirectStandardError (Join-Path $directorio 'motor-error.txt')
    if ($p.WaitForExit(1200) -and $p.ExitCode -ne 0) { throw "Windows no pudo ejecutar el proceso. Consulte $directorio\motor-error.txt." }
    Write-Host "Tareas en segundo plano (PID $($p.Id)). Puede cerrar esta consola."
    Write-Host "El aviso final aparecera en el escritorio. Informe: $registro"

    $mostradas = 0
    $reloj = [Diagnostics.Stopwatch]::StartNew()
    $etapa = 'Iniciando'
    do {
        $terminado = $p.HasExited
        $actual = @(Get-Content -LiteralPath $registro -Encoding UTF8)
        while ($mostradas -lt $actual.Count) {
            $mensaje = $actual[$mostradas++]
            Write-Host $mensaje
            if ($mensaje -like '* -> *') { $etapa = $mensaje }
        }
        # El informe final se escribe antes de abrir el aviso de escritorio.
        if ($actual -like 'Informe: *') { break }
        if ($terminado) { Write-Warning "El proceso termino sin resumen. Consulte $directorio\motor-error.txt."; break }
        Write-Progress -Activity 'AsistentePC' -Status ("{0} | Tiempo total {1:hh\:mm\:ss}" -f $etapa, $reloj.Elapsed)
        Start-Sleep -Milliseconds 700
    } while ($true)
    Write-Progress -Activity 'AsistentePC' -Completed
}
