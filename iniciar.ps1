param([string]$PaseZeroStart)
& {
    $aplicacion = {
    param([string]$pase)
    $ErrorActionPreference = 'Stop'

    $version = '1.4.1'
    $catalogo = [ordered]@{
        'Actualizaciones HP y Windows Update' = @('HP Image Assistant','Windows Update')
        'WHO Anthro y AnthroPlus' = @('WHO Anthro','WHO AnthroPlus')
        'Office' = @('Office')
        'Webex' = @('Webex')
        'Zoom' = @('Zoom')
        'Mozilla Firefox' = @('Mozilla Firefox')
        'SQL' = @('SSMS 18','SQL Express 2019')
        'Java' = @('Java')
        'PCTriage' = @('PCTriage')
        'SAP Logon' = @('SAP GUI','SAP Secure Login Client')
        'Python 3.15.2' = @('Python 3.15.2')
        'Power BI Desktop' = @('Power BI Desktop')
    }

    function Con-PantallaActiva([scriptblock]$accion) {
        $anterior = 0
        try {
            if (!('ZeroStart.Energia' -as [type])) {
                Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
namespace ZeroStart {
    public static class Energia {
        [DllImport("kernel32.dll")]
        public static extern uint SetThreadExecutionState(uint flags);
        public const uint Activo = 0x80000003; // ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED
    }
}
'@
            }
            $anterior = [ZeroStart.Energia]::SetThreadExecutionState([ZeroStart.Energia]::Activo)
            if (!$anterior) { Write-Warning 'Windows no pudo mantener activa la pantalla.' }
        } catch { Write-Warning 'La solicitud de pantalla activa no está disponible.' }
        try { & $accion } finally {
            if ($anterior) { [void][ZeroStart.Energia]::SetThreadExecutionState($anterior) }
        }
    }

    function Invoke-Mantenimiento {
        param([string[]]$Seleccion, [string]$Directorio)
        $ErrorActionPreference = 'Stop'
        $ProgressPreference = 'SilentlyContinue'
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $paseMedios = $env:ZEROSTART_PASE
        [Environment]::SetEnvironmentVariable('ZEROSTART_PASE', $null, 'Process')
        $tokenMedios = $env:ASISTENTEPC_MEDIOS_TOKEN
        [Environment]::SetEnvironmentVariable('ASISTENTEPC_MEDIOS_TOKEN', $null, 'Process')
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

        function Descargar($url, $nombre, $hash, $destino = $Directorio) {
            $ruta = Join-Path $destino $nombre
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

        function Progreso-Paquetes($mensaje) {
            Avance "$($conteo.Procesados)/$($conteo.Total) procesados - $mensaje"
        }

        function Codigo-HP($proceso, $carpeta) {
            # HPIA puede devolver 0 al proceso y detallar el error en su JSON.
            $json = Get-ChildItem -LiteralPath $carpeta -Filter '*.json' -File | Select-Object -First 1
            if ($proceso -eq 0 -and $json) {
                $datos = Get-Content -LiteralPath $json.FullName -Raw -Encoding UTF8 | ConvertFrom-Json
                if ($null -ne $datos.HPIA.ExitCode) { return [int]$datos.HPIA.ExitCode }
            }
            return $proceso
        }

        function Actualizar-HP {
            Avance 'Comprobando el equipo'
            $fabricante = (Get-CimInstance Win32_ComputerSystem).Manufacturer
            if ($fabricante -notmatch '^(HP\b|Hewlett[- ]Packard)') {
                Anotar 'HP Image Assistant' 'NO APLICA' "Fabricante del equipo: $fabricante."
                return
            }
            $esperaHP = Get-Random -Minimum 0 -Maximum 21
            if ($esperaHP) {
                Avance "Inicio escalonado: esperando $esperaHP s antes de consultar HP"
                Start-Sleep -Seconds $esperaHP
            }
            Avance 'Preparando HP Image Assistant'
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
            $informes = Join-Path $Directorio 'InformesHP'
            $opciones = '/Operation:Analyze /Selection:All /InstallType:All /Silent /IgnoreGenericOsError'
            $descargasHP = (New-Item -ItemType Directory -Path (Join-Path $staging 'HP-Descargas')).FullName
            $extraidosHP = (New-Item -ItemType Directory -Path (Join-Path $staging 'HP-Extraidos')).FullName
            $opciones += ' /Debug /SoftPaqDownloadFolder:"{0}" /SoftPaqExtractFolder:"{1}"' -f $descargasHP,$extraidosHP
            $paquetes = [ordered]@{}
            foreach ($grupo in 'All','Accessories') {
                $inventario = (New-Item -ItemType Directory -Path (Join-Path $informes $grupo) -Force).FullName
                if ($grupo -eq 'All') { Avance 'Buscando BIOS, firmware, controladores y aplicaciones de HP' }
                else { Avance 'Buscando actualizaciones de accesorios HP' }
                try {
                    $codigo = Ejecutar $hp ("$opciones /Category:$grupo /Action:List " + ('/ReportFolder:"{0}"' -f $inventario))
                    $codigo = Codigo-HP $codigo $inventario
                    if ($codigo -eq 4096 -and $grupo -eq 'All') { Anotar $tarea 'NO APLICA' 'Plataforma no admitida por HP.'; return }
                    if ($codigo -in 256,257) { continue }
                    if ($codigo -ne 0) { throw "Analisis HP ($grupo): codigo $codigo. Consulte $inventario." }
                    $reporteValido = $false
                    foreach ($archivo in Get-ChildItem -LiteralPath $inventario -Filter '*.xml' -File) {
                        $xml = [xml]::new()
                        $xml.Load($archivo.FullName)
                        $raiz = $xml.SelectSingleNode('/*[local-name()="HPIA"]/*[local-name()="Recommendations"]')
                        if (!$raiz) { continue }
                        $reporteValido = $true
                        foreach ($rec in $raiz.SelectNodes('.//*[local-name()="Recommendation"]')) {
                            $categoria = $rec.ParentNode.LocalName
                            $grupoPaquete = if ($categoria -match '^Accessor') { 'Accessories' } else { $grupo }
                            $soluciones = @($rec.Solution.Softpaq | Where-Object { $_ })
                            if (!$soluciones.Count) {
                                Anotar $tarea 'PENDIENTE' "$categoria - recomendación sin paquete instalable. Consulte $($archivo.FullName)."
                            }
                            foreach ($sp in $soluciones) {
                                if ([string]$sp.Id -notmatch '^(?:sp)?(\d+)$') {
                                    Anotar $tarea 'PENDIENTE' "$categoria - identificador de paquete no reconocible. Consulte $($archivo.FullName)."
                                    continue
                                }
                                $id = $Matches[1]
                                if (!$paquetes.Contains($id)) {
                                    $paquetes[$id] = @{Grupo=$grupoPaquete; Categoria=$categoria}
                                }
                            }
                        }
                    }
                    if (!$reporteValido) { throw "Inventario HP ilegible. Consulte $inventario." }
                } catch { Anotar $tarea 'ERROR' $_.Exception.Message }
            }
            $conteo.Total = $paquetes.Count
            # Mantener el orden de HP. Agrupar solo controladores o software contiguos.
            $ids = @($paquetes.Keys)
            for ($i = 0; $i -lt $ids.Count;) {
                $id = $ids[$i]
                $categoria = $paquetes[$id].Categoria
                $grupo = $paquetes[$id].Grupo
                $lote = @($id)
                $i++
                while ($grupo -eq 'All' -and $i -lt $ids.Count -and $lote.Count -lt 4 -and $categoria -in 'Drivers','Software' -and
                       $paquetes[$ids[$i]].Categoria -eq $categoria -and $paquetes[$ids[$i]].Grupo -eq $grupo) {
                    $lote += $ids[$i]
                    $i++
                }
                $etiqueta = "$categoria - sp$($lote -join ', sp')"
                Progreso-Paquetes "Procesando $etiqueta"
                $carpeta = Join-Path $informes "sp$id"
                $null = New-Item -ItemType Directory -Path $carpeta
                $lista = Join-Path $carpeta 'paquetes.txt'
                Set-Content -LiteralPath $lista -Value $lote -Encoding ASCII
                try {
                    $argsHP = '/SPList:"{0}" /ReportFolder:"{1}"' -f $lista,$carpeta
                    $codigo = Ejecutar $hp "$opciones /Category:$grupo /Action:Install $argsHP"
                    $codigo = Codigo-HP $codigo $carpeta
                    switch ($codigo) {
                        0    { Anotar $tarea 'OK' "$etiqueta procesado por HP." }
                        3010 { $estado.Reinicio = $true; Anotar $tarea 'OK' "$etiqueta procesado; HP solicita reiniciar." }
                        3011 { Anotar $tarea 'PENDIENTE' "$etiqueta contiene una instalación manual. Consulte $carpeta." }
                        257  { Anotar $tarea 'PENDIENTE' "HP no seleccionó paquetes de $etiqueta. Consulte $carpeta." }
                        256  { Anotar $tarea 'OK' "Sin actualizaciones aplicables para $etiqueta." }
                        default { throw "Código HP $codigo. Consulte $carpeta para ver el resultado de cada paquete." }
                    }
                } catch { Anotar $tarea 'ERROR' "$etiqueta - $($_.Exception.Message)" }
                $conteo.Procesados += $lote.Count
                Progreso-Paquetes "Fin del intento: $etiqueta"
            }
        }

        function Actualizar-Windows {
            Avance 'Conectando con Windows Update'
            $sesion = New-Object -ComObject Microsoft.Update.Session
            $sesion.ClientApplicationID = 'AsistentePC'
            Avance 'Buscando actualizaciones'
            $busqueda = $sesion.CreateUpdateSearcher().Search("IsInstalled=0 and IsHidden=0 and IsAssigned=1")
            if ($busqueda.ResultCode -ne 2) {
                Anotar 'Windows Update' 'ERROR' "Busqueda incompleta (resultado $($busqueda.ResultCode)). Vuelva a ejecutar el menu."
            }
            if ($busqueda.ResultCode -eq 2 -or $busqueda.Updates.Count) { $conteo.Total = $busqueda.Updates.Count }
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
                        $conteo.Procesados++
                        Progreso-Paquetes $u.Title
                        continue
                    }
                    if (!$u.EulaAccepted) { $u.AcceptEula() }
                    $lista = New-Object -ComObject Microsoft.Update.UpdateColl
                    $null = $lista.Add($u)
                    if (!$u.IsDownloaded) {
                        $descarga = $sesion.CreateUpdateDownloader()
                        $descarga.Updates = $lista
                        Progreso-Paquetes "Descargando: $($u.Title)"
                        $detalle = $descarga.Download().GetUpdateResult(0)
                        if ($detalle.ResultCode -ne 2) { throw ('Descarga: 0x{0:X8}' -f $detalle.HResult) }
                    }
                    $instalador.ForceQuiet = $true
                    $instalador.AllowSourcePrompts = $false
                    $instalador.Updates = $lista
                    Progreso-Paquetes "Instalando: $($u.Title)"
                    $resultado = $instalador.Install()
                    $detalle = $resultado.GetUpdateResult(0)
                    if ($resultado.RebootRequired -or $detalle.RebootRequired) { $estado.Reinicio = $true }
                    if ($detalle.ResultCode -ne 2) { throw ('Instalacion: 0x{0:X8}' -f $detalle.HResult) }
                    Anotar 'Windows Update' 'OK' $u.Title
                } catch { Anotar 'Windows Update' 'ERROR' "$($u.Title) - $($_.Exception.Message)" }
                $conteo.Procesados++
                Progreso-Paquetes $u.Title
            }
        }

        function Producto-Registrado($nombre) {
            $ruta = 'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
            $patron = '^' + [regex]::Escape($nombre) + '(?:\s+(?:version\s+)?\d[\d.]*)?$'
            foreach ($ubicacion in 'LocalMachine','CurrentUser') {
                foreach ($vista in 'Registry64','Registry32') {
                    $raiz = [Microsoft.Win32.RegistryKey]::OpenBaseKey($ubicacion,$vista)
                    try {
                        $productos = $raiz.OpenSubKey($ruta)
                        if (!$productos) { continue }
                        try {
                            foreach ($id in $productos.GetSubKeyNames()) {
                                try { $producto = $productos.OpenSubKey($id) }
                                catch [System.Security.SecurityException] { continue }
                                catch [UnauthorizedAccessException] { continue }
                                if (!$producto) { continue }
                                try { if ($producto.GetValue('DisplayName') -match $patron) { return $true } }
                                finally { $producto.Dispose() }
                            }
                        } finally { $productos.Dispose() }
                    } finally { $raiz.Dispose() }
                }
            }
            return $false
        }

        function Instalar-Anthro($nombre, $url, $hash, $archivo) {
            if (Producto-Registrado $nombre) { Anotar $nombre 'OK' 'Ya figura instalado.'; return }
            Avance 'Descargando y verificando el instalador'
            $zip = Descargar $url "$archivo.zip" $hash
            $carpeta = Join-Path $Directorio $nombre
            Expand-Archive -LiteralPath $zip -DestinationPath $carpeta
            Avance 'Instalando'
            $codigo = Ejecutar (Join-Path $carpeta $archivo) ('/SP- /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /RESTARTEXITCODE=3010 /LOG="{0}"' -f (Join-Path $Directorio "$nombre.log"))
            if ($codigo -eq 3010) { $estado.Reinicio = $true }
            if ($codigo -notin 0,3010) { throw "El instalador devolvio $codigo. Consulte $nombre.log." }
            if (!(Producto-Registrado $nombre)) { throw "Instalacion sin confirmar en Windows. Consulte $nombre.log." }
            Anotar $nombre 'OK' 'Instalacion confirmada en Windows.'
        }

        function Obtener-Medio($archivo, $huella, $url) {
            $origen = Join-Path $carpetaMedios $archivo
            if (!(Test-Path -LiteralPath $origen -PathType Leaf)) {
                if ($url) { return Descargar $url $archivo $huella $staging }
                throw [IO.FileNotFoundException]::new("Falta $archivo en $carpetaMedios. Copie el paquete y repita la seleccion.")
            }
            $copia = Join-Path $staging $archivo
            Copy-Item -LiteralPath $origen -Destination $copia
            if ((Get-FileHash -LiteralPath $copia).Hash -ne $huella) { throw "La huella de $archivo no coincide con el instalador verificado." }
            return $copia
        }

        function Descargar-Privado($archivo, $huella) {
            if ($paseMedios) {
                $ruta = Join-Path $staging $archivo
                try {
                    $enlaces = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($paseMedios)) | ConvertFrom-Json
                    $enlace = [uri]$enlaces.$archivo
                    if (!$enlace.IsAbsoluteUri -or $enlace.Scheme -ne 'https' -or $enlace.Host -ne 'release-assets.githubusercontent.com' -or !$enlace.IsDefaultPort -or $enlace.UserInfo) { throw 'Enlace inválido' }
                    $cliente = [Net.WebClient]::new()
                    try { $cliente.DownloadFile($enlace,$ruta) } finally { $cliente.Dispose() }
                } catch {
                    throw [IO.FileNotFoundException]::new("No se pudo descargar $archivo con el pase. Compruebe la conexión o genere un nuevo comando de acceso.")
                }
                Avance 'Verificando la descarga'
                if ((Get-FileHash -LiteralPath $ruta -Algorithm SHA256).Hash -ne $huella) { throw "La huella de $archivo no coincide con la versión verificada." }
                return $ruta
            }
            if (!$tokenMedios) {
                $rutaLlave = 'C:\SWSetup\sp174326\llave.txt'
                if ([IO.File]::Exists($rutaLlave)) {
                    try { $tokenMedios = [IO.File]::ReadAllText($rutaLlave).Trim() }
                    catch { throw [IO.IOException]::new("No se pudo leer $rutaLlave. Revise los permisos o indique el token en el menú.") }
                }
            }
            if (!$tokenMedios) {
                throw [IO.FileNotFoundException]::new('Para PCTriage o SAP, abra ZeroStart con el comando de acceso generado para el grupo de equipos o indique un token de lectura.')
            }
            $api = 'https://api.github.com/repos/W1lm3rf/AsistentePC-medios/releases'
            $cabeceras = @{Authorization="Bearer $tokenMedios"; Accept='application/vnd.github+json'}
            $ruta = Join-Path $staging $archivo
            try {
                $release = Invoke-RestMethod -Uri "$api/tags/v1" -Headers $cabeceras -UserAgent 'AsistentePC'
                $recurso = $release.assets | Where-Object name -CEQ $archivo | Select-Object -First 1
                if (!$recurso.id) { throw "La publicación v1 no contiene $archivo." }
                # HttpWebRequest quita Authorization al seguir la redirección al almacén de GitHub.
                $peticion = [Net.HttpWebRequest]::Create("$api/assets/$([long]$recurso.id)")
                $peticion.UserAgent = 'AsistentePC'
                $peticion.Accept = 'application/octet-stream'
                $peticion.Headers['Authorization'] = $cabeceras.Authorization
                $respuesta = $peticion.GetResponse()
                try {
                    $salida = [IO.File]::Create($ruta)
                    try { $respuesta.GetResponseStream().CopyTo($salida) } finally { $salida.Dispose() }
                } finally { $respuesta.Dispose() }
            } catch {
                $causa = $_.Exception.GetBaseException()
                if ($causa.Response -and [int]$causa.Response.StatusCode -in 401,403,404) {
                    throw [IO.FileNotFoundException]::new('GitHub denegó el acceso. Verifique que el token tenga Contents de lectura en W1lm3rf/AsistentePC-medios y repita la selección.')
                }
                throw "No se pudo descargar $archivo desde la publicación privada v1. Compruebe la conexión y la disponibilidad del archivo."
            }
            Avance 'Verificando la descarga'
            if ((Get-FileHash -LiteralPath $ruta -Algorithm SHA256).Hash -ne $huella) { throw "La huella de $archivo no coincide con la versión publicada para ZeroStart." }
            return $ruta
        }

        function Validar-Microsoft($ruta) {
            $firma = Get-AuthenticodeSignature -LiteralPath $ruta
            if ($firma.Status -ne 'Valid' -or $firma.SignerCertificate.GetNameInfo('SimpleName',$false) -ne 'Microsoft Corporation') {
                throw "No se pudo verificar la firma de Microsoft en $ruta."
            }
        }

        function Revisar-Codigo([int]$codigo, [switch]$SAP) {
            if ($codigo -eq 0) { return }
            if ($codigo -in 3010,1641 -or ($SAP -and $codigo -in 129,130)) {
                $estado.Reinicio = $true
                $paso.Reinicio = $true
                return
            }
            if ($SAP -and $codigo -eq 145) { $estado.Reinicio = $true }
            throw "El instalador devolvio $codigo. Consulte los registros en $Directorio."
        }

        function Instalar-WinGet($id, $opciones) {
            $winget = (Get-Command winget.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
            if (!$winget) { throw [IO.FileNotFoundException]::new('Instale o actualice Instalador de aplicaciones (WinGet) y vuelva a intentarlo.') }
            Avance 'Descargando e instalando con WinGet'
            $log = Join-Path $Directorio "$id.log"
            $argsWG = 'install --id {0} --exact --source winget --silent --disable-interactivity --accept-package-agreements --accept-source-agreements --log "{1}" {2}' -f $id,$log,$opciones
            $codigo = Ejecutar $winget $argsWG
            # APPINSTALLER_CLI_ERROR_UPDATE_NOT_APPLICABLE
            if (('{0:X8}' -f [int]$codigo) -eq '8A15002B') { Anotar $tarea 'OK' 'WinGet informa que ya esta instalado y al dia.'; return }
            Revisar-Codigo $codigo
            Anotar $tarea 'OK' 'WinGet completo la instalacion.'
        }

        function Instalar-Office {
            $config = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue
            $producto = 'O365ProPlusRetail'
            if ($config.ProductReleaseIds -split ',' -contains $producto) { Anotar $tarea 'OK' 'Microsoft 365 Apps para empresas ya esta instalado.'; return }
            if ($config.ProductReleaseIds) {
                Anotar $tarea 'PENDIENTE' "Hay una edicion Click-to-Run existente ($($config.ProductReleaseIds)). Revise la licencia antes de cambiar la instalacion."
                return
            }
            Avance 'Descargando Office Deployment Tool'
            $odt = Join-Path $Directorio 'OfficeDeploymentTool.exe'
            Invoke-WebRequest -UseBasicParsing 'https://officecdn.microsoft.com/pr/wsus/setup.exe' -OutFile $odt
            Validar-Microsoft $odt
            $xml = Join-Path $Directorio 'office.xml'
            Set-Content -LiteralPath $xml -Encoding UTF8 -Value '<Configuration><Add OfficeClientEdition="64" Channel="Current"><Product ID="O365ProPlusRetail"><Language ID="es-es" /></Product></Add><Display Level="None" AcceptEULA="TRUE" /></Configuration>'
            Avance 'Instalando Microsoft 365 Apps'
            Revisar-Codigo (Ejecutar $odt ('/configure "{0}"' -f $xml))
            $final = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue
            if ($final.ProductReleaseIds -split ',' -notcontains $producto) { throw 'No se encontro el producto de Office despues de la instalacion.' }
            Anotar $tarea 'OK' 'Office instalado. La activacion depende de su licencia.'
        }

        function Instalar-SSMS {
            $ssms = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft SQL Server Management Studio 18\Common7\IDE\Ssms.exe'
            if (Test-Path -LiteralPath $ssms) { Anotar $tarea 'OK' 'SSMS 18 ya instalado.'; return }
            Avance 'Preparando SSMS 18'
            $exe = Obtener-Medio 'SSMS-Setup-ENU.exe' '4B6C6D464FF88617E365EB256A52EE129B0CA3EC711DD9DE00CAD0C94047A07A' 'https://download.microsoft.com/download/5/4/E/54EC1AD8-042C-4CA3-85AB-BA307CF73710/SSMS-Setup-ENU.exe'
            Avance 'Instalando SSMS 18'
            Revisar-Codigo (Ejecutar $exe '/install /quiet /norestart')
            if (!$paso.Reinicio -and !(Test-Path -LiteralPath $ssms)) { throw 'No se pudo confirmar SSMS 18 en su ubicacion predeterminada.' }
            Anotar $tarea 'OK' 'Instalador de SSMS finalizado.'
        }

        function Estado-Instancia {
            $raiz = 'HKLM:\SOFTWARE\Microsoft\Microsoft SQL Server'
            $id = (Get-ItemProperty "$raiz\Instance Names\SQL" -ErrorAction SilentlyContinue).MSSQLSERVER
            if ($id) {
                $datos = Get-ItemProperty "$raiz\$id\Setup" -ErrorAction SilentlyContinue
                if ($datos.Version -like '15.*' -and $datos.Edition -match 'Express' -and (Get-Service MSSQLSERVER -ErrorAction SilentlyContinue)) { return 'Instalada' }
                return 'Ocupada'
            }
            if (Get-Service MSSQLSERVER -ErrorAction SilentlyContinue) { return 'Ocupada' }
            return 'Libre'
        }

        function Diagnostico-SQL($inicioSQL) {
            $logs = Join-Path $env:ProgramFiles 'Microsoft SQL Server\150\Setup Bootstrap\Log'
            $resumen = Get-Item -LiteralPath (Join-Path $logs 'Summary.txt') -ErrorAction SilentlyContinue |
                Where-Object LastWriteTimeUtc -ge $inicioSQL
            $sesion = Get-ChildItem -LiteralPath $logs -Directory -ErrorAction SilentlyContinue |
                Where-Object Name -match '^\d{8}_\d{6}$' | Sort-Object Name -Descending | Select-Object -First 1
            $detalle = if ($sesion) {
                Get-Item -LiteralPath (Join-Path $sesion.FullName 'Detail.txt') -ErrorAction SilentlyContinue |
                    Where-Object LastWriteTimeUtc -ge $inicioSQL
            }
            $temporal = Get-ChildItem -LiteralPath $env:TEMP -File -Filter 'sqlsetup*.log' -ErrorAction SilentlyContinue |
                Where-Object LastWriteTimeUtc -ge $inicioSQL | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
            $copias = foreach ($log in $resumen,$detalle,$temporal) {
                if ($log) {
                    $destino = Join-Path $Directorio ('SQL-' + $log.Name)
                    try { Copy-Item -LiteralPath $log.FullName -Destination $destino; $destino } catch { $log.FullName }
                }
            }
            $motivo = if ($resumen) {
                $linea = Select-String -LiteralPath $resumen.FullName -Pattern '^\s*(Exit message|Mensaje de salida|Error description|Descripción del error)\s*:\s*(.+)' -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($linea) { $linea.Matches[0].Groups[2].Value.Trim() }
            }
            if ($copias) { return "$motivo Registros: $($copias -join ', ')." }
            return "SQL no dejó un registro nuevo. Revise $logs."
        }

        function Instalar-SQL {
            switch (Estado-Instancia) {
                'Instalada' { Anotar $tarea 'OK' 'SQL Express 2019 ya ocupa la instancia predeterminada.'; return }
                'Ocupada' { Anotar $tarea 'PENDIENTE' 'MSSQLSERVER ya esta ocupada. Revise la instancia existente.'; return }
            }
            Avance 'Descargando el medio de SQL Express 2019'
            $descargador = Obtener-Medio 'SQL2019-SSEI-Expr.exe' '37CC32717ABA3B6633071EC176C6728E05570CFA5CF4C67F54421A0A2B4493C2' 'https://go.microsoft.com/fwlink/?linkid=866658'
            $media = (New-Item -ItemType Directory -Path (Join-Path $staging 'SQLMedia')).FullName
            Revisar-Codigo (Ejecutar $descargador ('/ACTION=Download /MEDIATYPE=Core /LANGUAGE=en-US /MEDIAPATH="{0}" /QUIET' -f $media))
            $paquetes = @(Get-ChildItem -LiteralPath $media -Recurse -File -Filter 'SQLEXPR_x64_ENU.exe')
            if ($paquetes.Count -ne 1) { throw 'Falta el medio Core x64 de SQL Express 2019.' }
            Validar-Microsoft $paquetes[0].FullName
            Avance 'Extrayendo el medio en inglés de Microsoft'
            $extraido = Join-Path $media 'Core'
            Revisar-Codigo (Ejecutar $paquetes[0].FullName ('/q /x:"{0}"' -f $extraido))
            $setup = Join-Path $extraido 'setup.exe'
            Validar-Microsoft $setup
            Avance 'Instalando el motor en MSSQLSERVER'
            $inicioSQL = [datetime]::UtcNow
            $codigo = Ejecutar $setup '/Q /ENU /ACTION=Install /FEATURES=SQLENGINE /INSTANCENAME=MSSQLSERVER /ADDCURRENTUSERASSQLADMIN=True /IACCEPTSQLSERVERLICENSETERMS'
            if ($codigo -notin 0,3010,1641) {
                $diagnostico = Diagnostico-SQL $inicioSQL
                throw ('SQL Setup devolvió {0} (0x{0:X8}). {1}' -f [int]$codigo,$diagnostico)
            }
            Revisar-Codigo $codigo
            if (!$paso.Reinicio -and (Estado-Instancia) -ne 'Instalada') { throw 'No se pudo confirmar SQL Express 2019 en MSSQLSERVER.' }
            Anotar $tarea 'OK' 'Instalacion de la instancia predeterminada finalizada.'
        }

        function Verificar-Local {
            $bases = @($env:ProgramFiles, [Environment]::GetFolderPath('ProgramFilesX86'))
            switch ($tarea) {
                'SAP GUI' {
                    foreach ($baseSAP in $bases) {
                        $exe = Get-Item (Join-Path $baseSAP 'SAP\FrontEnd\SAPgui\saplogon.exe') -ErrorAction SilentlyContinue
                        if ($exe) { return $true }
                    }
                    return $false
                }
                'SAP Secure Login Client' {
                    return [bool](Get-Service 'sap.securelogin.service' -ErrorAction SilentlyContinue)
                }
                'Python 3.15.2' { return (Producto-Registrado 'Python 3.15.2 (64-bit)') }
                'Power BI Desktop' {
                    return (Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'Microsoft Power BI Desktop\bin\PBIDesktop.exe'))
                }
                'PCTriage' { return (Producto-Registrado 'PCTriage') }
            }
        }

        function Instalar-Local($archivo,$huella,$argumentos,[switch]$MSI,[switch]$SAP,[switch]$Nube) {
            try {
                if ($Nube) {
                    if ($MSI -and (Verificar-Local)) { Anotar $tarea 'OK' 'Ya instalado.'; return }
                    $origenIntune = Join-Path $base "MediosIntune\v1\$archivo"
                    if (!$paseMedios -and (Test-Path -LiteralPath $origenIntune -PathType Leaf)) {
                        Avance 'Verificando el instalador distribuido por Intune'
                        $ruta = Join-Path $staging $archivo
                        Copy-Item -LiteralPath $origenIntune -Destination $ruta
                        if ((Get-FileHash -LiteralPath $ruta -Algorithm SHA256).Hash -ne $huella) {
                            throw "El instalador de Intune no coincide con la versión verificada. Repare ZeroStart Medios v1 en Intune."
                        }
                    } else {
                        Avance 'Descargando desde GitHub'
                        $ruta = Descargar-Privado $archivo $huella
                    }
                } else {
                    Avance 'Verificando el instalador'
                    $ruta = Obtener-Medio $archivo $huella
                }
                Avance 'Instalando'
                if ($MSI) {
                    $argsMSI = '/i "{0}" /qn /norestart /L*v "{1}"' -f $ruta,(Join-Path $Directorio 'PCTriage.log')
                    $codigo = Ejecutar (Join-Path $env:windir 'System32\msiexec.exe') $argsMSI
                } else { $codigo = Ejecutar $ruta $argumentos }
                Revisar-Codigo $codigo -SAP:$SAP
                if (!$paso.Reinicio -and !(Verificar-Local)) { throw "El instalador termino pero no se pudo confirmar $tarea en Windows." }
                Anotar $tarea 'OK' 'Instalacion finalizada.'
            } finally {
                if ($Nube) {
                    $copia = Join-Path $staging $archivo
                    if (Test-Path -LiteralPath $copia -PathType Leaf) { Remove-Item -LiteralPath $copia -Force }
                }
            }
        }

        $carpetaMedios = Get-Content -LiteralPath (Join-Path $Directorio 'origen.txt') -Encoding UTF8 -ErrorAction SilentlyContinue
        if (!$carpetaMedios) { $carpetaMedios = $env:ASISTENTEPC_INSTALADORES }
        if (!$carpetaMedios) { $carpetaMedios = Join-Path $env:SystemDrive 'SWSetup\sp174326\instaladores-desde-MV' }
        $staging = Join-Path $Directorio 'Paquetes'
        $bloqueo = $null
        try {
            $archivoBloqueo = Join-Path $base 'ejecucion.lock'
            for ($intento = 0; !$bloqueo; $intento++) {
                try { $bloqueo = [IO.File]::Open($archivoBloqueo, 'OpenOrCreate', 'ReadWrite', 'None') }
                catch [IO.IOException] {
                    $causa = $_.Exception.GetBaseException()
                    $codigo = $causa.HResult -band 0xffff
                    if ($codigo -notin 32,33) { throw "No se pudo abrir $archivoBloqueo (Windows $codigo). $($causa.Message)" }
                    if ($intento -ge 8) { throw "Windows mantiene ocupado $archivoBloqueo (código $codigo). Vuelva a abrir ZeroStart para consultar la sesión activa. Si no aparece, revise qué proceso tiene abierto ese archivo." }
                    Start-Sleep -Milliseconds 250
                }
            }
            $null = New-Item -ItemType Directory -Path $staging
            $tareas = [ordered]@{'HP Image Assistant' = { Actualizar-HP }; 'Windows Update' = { Actualizar-Windows }}
            $tareas['WHO Anthro'] = { Instalar-Anthro 'WHO Anthro' 'https://cdn.who.int/media/docs/default-source/child-growth/child-growth-standards/software/who_anthro_setup.zip' 'E5DCBD4F11EBA3FD523D9A30C06F4CA69C25CE8865EB0E0D2A280197F1DC1B60' 'WHO_Anthro_setup.exe' }
            $tareas['WHO AnthroPlus'] = { Instalar-Anthro 'WHO AnthroPlus' 'https://cdn.who.int/media/docs/default-source/child-growth/growth-reference-5-19-years/who_anthroplus_setup.zip' 'CA716CBD3F427C1AB8405AD58135B5D4EDF791325D9AE8CDC24CB8ACCE2F1785' 'WHO_AnthroPlus_setup.exe' }
            $tareas['Office'] = { Instalar-Office }
            $tareas['Webex'] = { Instalar-WinGet 'Cisco.Webex' '--scope machine' }
            $tareas['Zoom'] = { Instalar-WinGet 'Zoom.Zoom' '--scope machine' }
            $tareas['Mozilla Firefox'] = { Instalar-WinGet 'Mozilla.Firefox' '--scope machine' }
            $tareas['SSMS 18'] = { Instalar-SSMS }
            $tareas['SQL Express 2019'] = { Instalar-SQL }
            $tareas['Java'] = { Instalar-WinGet 'Oracle.JavaRuntimeEnvironment' '--architecture x86 --scope machine' }
            $tareas['PCTriage'] = {
                Instalar-Local 'PCTriage.msi' 'E6A467F87952992424185B5EEB8D28E34E9591405220E298346D372AC795900F' '' -MSI -Nube
            }
            $tareas['SAP GUI'] = { Instalar-Local 'SAPGUI_800_6-80006341.Aplicacion.exe' '0EE74AC88428DB86EA433E329AC17493AC1645A54624F9BD2672DF7B004171DF' '/silent /product="SAPGUI"' -SAP -Nube }
            $tareas['SAP Secure Login Client'] = { Instalar-Local 'SAPSetupSLC02_4-80001954.1.Complemento.exe' '484147BB5BB769C47E9F4BE549113C1431554E1D394B989DF47D59EC2DD44159' '/silent /product="SLC"' -SAP -Nube }
            $tareas['Python 3.15.2'] = {
                $archivo = 'python-3.15.2-amd64 PYTHON.exe'
                if (Producto-Registrado 'Python 3.15.2 (64-bit)') { Anotar $tarea 'OK' 'Ya instalado.' }
                elseif (Test-Path -LiteralPath (Join-Path $carpetaMedios $archivo)) {
                    Instalar-Local $archivo '06E225A228191B0F4D1DCF6905FBB21BF9F6970D13A2EC63137AB9BEE76F15AA' '/quiet InstallAllUsers=1 Include_test=0'
                } else { Instalar-WinGet 'Python.Python.3.15' '--version 3.15.2 --architecture x64 --scope machine' }
            }
            $tareas['Power BI Desktop'] = {
                $archivo = 'PBI POWER BI DesktopSetup_x64.exe'
                if (Verificar-Local) { Anotar $tarea 'OK' 'Ya instalado.' }
                elseif (Test-Path -LiteralPath (Join-Path $carpetaMedios $archivo)) {
                    Instalar-Local $archivo '55E8EE44AA908D75EDAED4BDB1A34863F41C047951F3724F298486FE07049F2D' '-quiet -norestart ACCEPT_EULA=1'
                } else { Instalar-WinGet 'Microsoft.PowerBI' '--architecture x64 --scope machine' }
            }
            $dependencias = @{'SQL Express 2019'='SSMS 18'; 'SAP Secure Login Client'='SAP GUI'}
            $listos = @{}
            foreach ($tarea in $tareas.Keys) {
                if ($tarea -notin $Seleccion) { continue }
                $paso = @{Reinicio=$false}
                $conteo = @{Total=$null; Procesados=0}
                $inicio = $lineas.Count
                try {
                    if ($dependencias.ContainsKey($tarea) -and !$listos[$dependencias[$tarea]]) {
                        Anotar $tarea 'PENDIENTE' "Complete primero $($dependencias[$tarea]) y atienda cualquier reinicio pendiente."
                    } else { & $tareas[$tarea] }
                } catch [IO.FileNotFoundException] { Anotar $tarea 'PENDIENTE' $_.Exception.Message }
                catch { Anotar $tarea 'ERROR' $_.Exception.Message }
                $resultados = $lineas.GetRange($inicio, $lineas.Count - $inicio)
                $listos[$tarea] = !$paso.Reinicio -and !($resultados -match '^\[(ERROR|PENDIENTE|NO APLICA)\]')
                $fin = if ($resultados -match '^\[ERROR\]') { 'Finalizado con errores' }
                elseif ($resultados -match '^\[PENDIENTE\]') { 'Requiere atencion' }
                elseif ($resultados -match '^\[NO APLICA\]') { 'No aplica' }
                elseif ($conteo.Total -eq 0) { 'Sin actualizaciones pendientes' }
                else { 'Completado' }
                if ($conteo.Total -gt 0) { Progreso-Paquetes $fin } else { Avance $fin }
            }
            try { if ((New-Object -ComObject Microsoft.Update.SystemInfo).RebootRequired) { $estado.Reinicio = $true } }
            catch { Anotar 'Reinicio' 'PENDIENTE' 'Compruebe en Windows Update si hay un reinicio pendiente.' }
        } catch { Anotar 'ZeroStart' 'ERROR' $_.Exception.Message }
        finally {
            if ($bloqueo) {
                $bloqueo.Dispose()
                $ubicacion = Get-Item -LiteralPath $staging -ErrorAction SilentlyContinue
                if ($ubicacion -and $ubicacion.Parent.FullName -eq [IO.Path]::GetFullPath($Directorio) -and $ubicacion.Name -eq 'Paquetes') {
                    Remove-Item -LiteralPath $ubicacion.FullName -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
        }

        $titulo = if ($estado.Fallos) { 'Finalizado con errores' } elseif ($estado.Pendientes) { 'Finalizado con pasos pendientes' } else { 'Proceso completado' }
        $reinicio = if ($estado.Reinicio) { 'Nota: reinicie el equipo para aplicar las actualizaciones. Guarde su trabajo, reinicie y repita el menu para comprobar lo pendiente.' } else { 'Sin solicitud de reinicio detectada.' }
        $avisos = @($lineas | Where-Object { $_ -match '^\[(ERROR|PENDIENTE|NO APLICA)\]' } | Select-Object -First 3)
        $texto = (@("$titulo. Errores: $($estado.Fallos). Pasos pendientes: $($estado.Pendientes).", $reinicio) + $avisos + @("Informe: $registro")) -join [Environment]::NewLine
        Add-Content -LiteralPath $registro -Value $texto -Encoding UTF8
    }

    Add-Type -AssemblyName PresentationFramework
    function Buscar-TrabajoActivo($base) {
        $raiz = Join-Path $base 'Informes'
        if (!(Test-Path -LiteralPath $raiz -PathType Container)) { return }
        $patron = '(?i)\s-File\s+"(' + [regex]::Escape($raiz) + '\\\d{8}-\d{6}-[0-9a-f]{8})\\trabajo\.ps1"\s*$'
        foreach ($motorActivo in Get-CimInstance Win32_Process -Filter "Name='powershell.exe'") {
            if ($motorActivo.CommandLine -notmatch $patron) { continue }
            $carpeta = $Matches[1]
            $informe = Join-Path $carpeta 'resultado.txt'
            $seleccionActiva = @(Get-Content -LiteralPath (Join-Path $carpeta 'seleccion.txt') -Encoding UTF8 -ErrorAction SilentlyContinue)
            if (!$seleccionActiva.Count -or !(Test-Path -LiteralPath $informe -PathType Leaf)) { continue }
            if ((Get-Content -LiteralPath $informe -Tail 1 -Encoding UTF8 -ErrorAction SilentlyContinue) -like 'Informe: *') { continue }
            $proceso = Get-Process -Id $motorActivo.ProcessId -ErrorAction SilentlyContinue
            if ($proceso -and !$proceso.HasExited -and [math]::Abs(($proceso.StartTime - $motorActivo.CreationDate).TotalSeconds) -lt 2) {
                return @{Proceso=$proceso; Registro=$informe; Seleccion=$seleccionActiva; Recuperado=$true}
            }
        }
    }

    function Iniciar-Trabajo([string[]]$seleccion) {
        $identidad = [Security.Principal.WindowsIdentity]::GetCurrent()
        if (!([Security.Principal.WindowsPrincipal]::new($identidad)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            throw 'Abre PowerShell como administrador y vuelve a ejecutar el comando.'
        }
        if (![Environment]::Is64BitProcess) { throw 'Abre PowerShell de 64 bits y vuelve a ejecutar el comando.' }
        $base = Join-Path $env:ProgramFiles 'AsistentePC'
        $null = [IO.Directory]::CreateDirectory($base)
        $puerta = $null
        try {
            # Serializar la búsqueda y el lanzamiento entre ventanas de este equipo.
            for ($i=0; !$puerta; $i++) {
                try { $puerta = [IO.File]::Open((Join-Path $base 'inicio.lock'),'OpenOrCreate','ReadWrite','None') }
                catch [IO.IOException] {
                    if (($_.Exception.GetBaseException().HResult -band 0xffff) -notin 32,33 -or $i -ge 40) { throw }
                    Start-Sleep -Milliseconds 100
                }
            }
            $activo = Buscar-TrabajoActivo $base
            if ($activo) { $ui.TokenMedios.Clear(); return $activo }
            return (Lanzar-Trabajo $seleccion $base)
        } finally { if ($puerta) { $puerta.Dispose() } }
    }

    function Leer-AccesoMedios([string]$entrada) {
        $entrada = $entrada.Trim()
        if (!$entrada) { return @{} }
        if ($entrada -cmatch '^(github_pat_|ghp_)[A-Za-z0-9_]+$') { return @{Token=$entrada} }
        # Tomar únicamente los datos del pase. El contenido pegado nunca se ejecuta.
        if ($entrada -match "'([A-Za-z0-9+/=]+)'\s*$") { $entrada = $Matches[1] }
        try {
            $datos = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($entrada)) | ConvertFrom-Json
            foreach ($archivo in 'PCTriage.msi','SAPGUI_800_6-80006341.Aplicacion.exe','SAPSetupSLC02_4-80001954.1.Complemento.exe') {
                $url = [uri]$datos.$archivo
                if (!$url.IsAbsoluteUri -or $url.Scheme -ne 'https' -or $url.Host -ne 'release-assets.githubusercontent.com' -or !$url.IsDefaultPort -or $url.UserInfo) { throw 'URL' }
                if ($url.Query -notmatch '(?:[?&])se=([^&]+)') { throw 'Fecha' }
                $fin = [datetimeoffset]::Parse([uri]::UnescapeDataString($Matches[1]))
                if ($fin -le [datetimeoffset]::UtcNow) { return @{Caducado=$true} }
            }
        } catch { throw 'Pega el comando completo del generador privado de ZeroStart o un token de lectura válido.' }
        return @{Pase=$entrada}
    }

    function Lanzar-Trabajo([string[]]$seleccion, $base) {
        $acceso = @{}
        if ($seleccion -contains 'PCTriage' -or $seleccion -contains 'SAP GUI') {
            if ($pase) { $acceso = Leer-AccesoMedios $pase }
            if ($ui.TokenMedios.Password.Length) { $acceso = Leer-AccesoMedios $ui.TokenMedios.Password }
            if ($acceso.Caducado) { throw 'El pase de descarga ha caducado. Abre el acceso corto de ZeroStart y pega un pase nuevo del generador privado.' }
        }
        $directorio = Join-Path $base ('Informes\{0}-{1}' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), [guid]::NewGuid().ToString('N').Substring(0,8))
        $null = New-Item -ItemType Directory -Path $directorio -Force
        $trabajo = Join-Path $directorio 'trabajo.ps1'
        $contenido = @(
            '# AsistentePC - proceso de mantenimiento'
            'function Con-PantallaActiva {'
            (Get-Item Function:\Con-PantallaActiva).Definition
            '}'
            'function Invoke-Mantenimiento {'
            (Get-Item Function:\Invoke-Mantenimiento).Definition
            '}'
            'Con-PantallaActiva { Invoke-Mantenimiento @(Get-Content -LiteralPath (Join-Path $PSScriptRoot "seleccion.txt") -Encoding UTF8) $PSScriptRoot }'
        )
        Set-Content -LiteralPath (Join-Path $directorio 'seleccion.txt') -Value $seleccion -Encoding UTF8
        Set-Content -LiteralPath (Join-Path $directorio 'origen.txt') -Value $ui.Medios.Tag -Encoding UTF8
        Set-Content -LiteralPath $trabajo -Value $contenido -Encoding UTF8
        $registro = Join-Path $directorio 'resultado.txt'
        Set-Content -LiteralPath $registro -Value "ZeroStart v$version · Edición Forja. Seleccion: $($seleccion -join ', '). Inicio: $(Get-Date -Format s)" -Encoding UTF8
        $motor = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $paseAnterior = $env:ZEROSTART_PASE
        $tokenAnterior = $env:ASISTENTEPC_MEDIOS_TOKEN
        try {
            [Environment]::SetEnvironmentVariable('ZEROSTART_PASE', $null, 'Process')
            if ($seleccion -contains 'PCTriage' -or $seleccion -contains 'SAP GUI') {
                if ($acceso.Pase) { $env:ZEROSTART_PASE = $acceso.Pase }
                if ($acceso.Token) { $env:ASISTENTEPC_MEDIOS_TOKEN = $acceso.Token }
            } else {
                [Environment]::SetEnvironmentVariable('ASISTENTEPC_MEDIOS_TOKEN', $null, 'Process')
            }
            $p = Start-Process $motor -ArgumentList ('-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "{0}"' -f $trabajo) -PassThru -WindowStyle Hidden -RedirectStandardError (Join-Path $directorio 'motor-error.txt')
        } finally {
            [Environment]::SetEnvironmentVariable('ZEROSTART_PASE', $paseAnterior, 'Process')
            [Environment]::SetEnvironmentVariable('ASISTENTEPC_MEDIOS_TOKEN', $tokenAnterior, 'Process')
            $ui.TokenMedios.Clear()
        }
        return @{Proceso=$p; Registro=$registro; Seleccion=$seleccion; Recuperado=$false}
    }

    [xml]$vista = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
 Title="ZeroStart" Width="1030" Height="532" MinWidth="420" MinHeight="350" WindowStartupLocation="CenterScreen"
 Background="#14151D" FontFamily="Segoe UI" Foreground="#F3F5F7" UseLayoutRounding="True">
 <Window.Resources>
  <Style TargetType="CheckBox"><Setter Property="Foreground" Value="#F3F5F7"/>
   <Setter Property="Margin" Value="4"/><Setter Property="MinHeight" Value="91"/><Setter Property="Cursor" Value="Hand"/>
   <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
    <Border x:Name="Card" BorderBrush="#515564" BorderThickness="2" Background="#242733" CornerRadius="8" Padding="10,7">
     <StackPanel><Border x:Name="Mark" HorizontalAlignment="Right" Width="18" Height="18" CornerRadius="3" BorderThickness="1" BorderBrush="#89919F"><TextBlock x:Name="Tick" Text="✓" Visibility="Hidden" HorizontalAlignment="Center" Foreground="#102922"/></Border>
      <ContentPresenter Margin="0,4,0,2"/></StackPanel>
    </Border>
    <ControlTemplate.Triggers>
     <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Card" Property="BorderBrush" Value="#6DAD9E"/></Trigger>
     <Trigger Property="IsChecked" Value="True"><Setter TargetName="Card" Property="Background" Value="#203638"/><Setter TargetName="Card" Property="BorderBrush" Value="#41C69B"/><Setter TargetName="Mark" Property="Background" Value="#41C69B"/><Setter TargetName="Tick" Property="Visibility" Value="Visible"/></Trigger>
     <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Card" Property="BorderBrush" Value="#9DE6FF"/></Trigger>
    </ControlTemplate.Triggers>
   </ControlTemplate></Setter.Value></Setter>
  </Style>
  <Style TargetType="Button">
   <Setter Property="Cursor" Value="Hand"/><Setter Property="Background" Value="#292D39"/>
   <Setter Property="Foreground" Value="#F3F5F7"/><Setter Property="Padding" Value="18,12"/>
   <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
   <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
    <Border Name="Box" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}" BorderBrush="#535B69" BorderThickness="2" CornerRadius="9">
     <ContentPresenter VerticalAlignment="Center" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" RecognizesAccessKey="True"/>
    </Border>
    <ControlTemplate.Triggers>
     <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Box" Property="Opacity" Value=".45"/></Trigger>
     <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="#54CBA7"/></Trigger>
     <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="#9DE6FF"/></Trigger>
     <Trigger Property="IsPressed" Value="True"><Setter TargetName="Box" Property="Opacity" Value="0.78"/></Trigger>
    </ControlTemplate.Triggers>
   </ControlTemplate></Setter.Value></Setter>
  </Style>
 </Window.Resources>
 <DockPanel>
  <Border DockPanel.Dock="Top" Padding="26,17" Background="#192A29">
   <DockPanel><TextBlock DockPanel.Dock="Right" Name="Tiempo" Foreground="#A6D6C9" VerticalAlignment="Center"/>
    <StackPanel Orientation="Horizontal"><TextBlock FontSize="21" Foreground="#47CDA3" FontWeight="Bold" Text="⏻  "/>
     <TextBlock FontSize="21" Foreground="White" FontWeight="SemiBold" Text="ZeroStart"/><TextBlock Name="Edicion" Margin="8,0,0,0" FontSize="17" Foreground="#B6C8C4" VerticalAlignment="Center"/></StackPanel>
   </DockPanel>
  </Border>
  <ScrollViewer VerticalScrollBarVisibility="Auto">
   <StackPanel Margin="26,20,26,18">
    <TextBlock Name="Titulo" FontSize="27" FontWeight="SemiBold" TextWrapping="Wrap" Text="¿Qué quieres instalar o actualizar?"/>
    <TextBlock Name="Descripcion" Margin="0,4,0,15" Foreground="#BAC3D1" FontSize="14" TextWrapping="Wrap" Text="Selecciona los programas y pulsa Instalar."/>
    <StackPanel Name="Planes">
     <UniformGrid Name="Opciones" Columns="6"/>
     <StackPanel Name="AccesoMedios" Margin="4,8,4,0" Visibility="Collapsed">
      <Button Name="GenerarPase" Content="Abrir generador privado en GitHub" HorizontalAlignment="Left" Margin="0,0,0,5"/>
      <TextBlock Text="Acceso a PCTriage y SAP" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <PasswordBox Background="#242733" Foreground="#F3F5F7" CaretBrush="#58D6AC" BorderBrush="#89919F" Name="TokenMedios" Margin="0,4,0,0" Padding="5" MaxWidth="420" HorizontalAlignment="Stretch" AutomationProperties.Name="Pase privado o token de lectura"/>
      <TextBlock Foreground="#BAC3D1" TextWrapping="Wrap" Text="Pega el comando del generador privado o tu token de lectura. Si este equipo ya tiene la llave configurada, deja el campo vacío."/>
     </StackPanel>
     <DockPanel Margin="4,21,4,0">
      <Button DockPanel.Dock="Right" Name="Instalar" Background="#116B55" HorizontalContentAlignment="Center" MinWidth="132" Content="Instalar" IsEnabled="False"/>
      <Button Name="Medios" DockPanel.Dock="Left" Content="Carpeta de instaladores…" Margin="0,0,12,0" Visibility="Collapsed"/>
      <TextBlock Name="Cantidad" Text="0 seleccionados" VerticalAlignment="Center" Foreground="#BAC3D1"/>
     </DockPanel>
    </StackPanel>
    <StackPanel Name="Tareas"/>
    <TextBlock Name="Nota" Margin="0,12,0,8" FontSize="14" FontWeight="SemiBold" TextWrapping="Wrap"/>
    <WrapPanel>
     <Button Name="Informe" Visibility="Collapsed" Content="Abrir informe"/>
     <Button Name="Volver" Margin="8,0,0,0" Visibility="Collapsed" Content="Volver al menú"/>
    </WrapPanel>
   </StackPanel>
  </ScrollViewer>
 </DockPanel>
</Window>
'@
    $ventana = [Windows.Markup.XamlReader]::Load([Xml.XmlNodeReader]::new($vista))
    $ventana.Title = "ZeroStart v$version · Edición Forja"
    $ventana.FindName('Edicion').Text = "v$version · Edición Forja"
    $ui = @{}
    foreach ($nombre in 'Titulo','Descripcion','Planes','Opciones','Instalar','Medios','AccesoMedios','GenerarPase','TokenMedios','Cantidad','Tareas','Tiempo','Nota','Informe','Volver') {
        $ui[$nombre] = $ventana.FindName($nombre)
    }
    $menu = @{Titulo=$ui.Titulo.Text; Descripcion=$ui.Descripcion.Text; Altura=$ventana.Height}
    $filas = @{}
    $sesionUI = @{Trabajo=$null; Leidas=0; Bytes=-1; EtapaHP=$null; Reloj=$null; Resumen=''; Final=$false}
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(650)

    function Agregar-Fila($nombre) {
        $panel = [Windows.Controls.StackPanel]::new()
        $panel.Margin = '0,6,0,7'
        $etiqueta = [Windows.Controls.TextBlock]::new()
        $etiqueta.Text = $nombre
        $etiqueta.FontWeight = 'SemiBold'
        $etiqueta.FontSize = 15
        $detalle = [Windows.Controls.TextBlock]::new()
        $detalle.TextWrapping = 'Wrap'
        $detalle.Text = 'En espera'
        $detalle.Foreground = '#C3CAD6'
        $barra = [Windows.Controls.ProgressBar]::new()
        $barra.Height = 4
        $barra.Margin = '0,5,0,0'
        $barra.Foreground = '#35BA91'
        $barra.Background = '#333945'
        foreach ($control in $etiqueta,$detalle,$barra) { $null = $panel.Children.Add($control) }
        $null = $ui.Tareas.Children.Add($panel)
        $filas[$nombre] = @{Detalle=$detalle; Barra=$barra; Aviso=''}
    }

    function Mostrar-Linea($linea) {
        if ($linea -match '^\[(ERROR|PENDIENTE|NO APLICA)\] (.+?) - (.+)$' -and $filas.ContainsKey($Matches[2])) {
            $fila = $filas[$Matches[2]]
            $fila.Aviso = $Matches[3]
            $fila.Detalle.Text = "$($Matches[1]): $($fila.Aviso)"
            $fila.Detalle.Foreground = '#FFC28A'
        } elseif ($linea -match '^(.+?) -> (.+)$' -and $filas.ContainsKey($Matches[1])) {
            $fila = $filas[$Matches[1]]
            $detalle = $Matches[2]
            if ($Matches[1] -eq 'HP Image Assistant') {
                $sesionUI.EtapaHP = @{Texto=$detalle; Desde=$sesionUI.Reloj.Elapsed}
                if ($detalle -match '(Completado|Sin actualizaciones pendientes|Requiere atencion|Finalizado con errores|No aplica)$') { $sesionUI.EtapaHP = $null }
            }
            $fila.Detalle.Text = $detalle
            $fila.Barra.IsIndeterminate = $false
            if ($detalle -match '^(\d+)/(\d+) procesados') {
                $fila.Barra.Value = 100 * [int]$Matches[1] / [int]$Matches[2]
                if ($fila.Aviso -and $detalle -match 'Finalizado con errores|Requiere atencion') { $fila.Detalle.Text = "$detalle - $($fila.Aviso)" }
            } elseif ($detalle -in 'Completado','Sin actualizaciones pendientes') { $fila.Barra.Value = 100 }
            elseif ($fila.Aviso) { $fila.Detalle.Text = "$detalle - $($fila.Aviso)" }
            else { $fila.Barra.IsIndeterminate = $true }
        } elseif ($linea -match '^(Proceso completado|Finalizado con errores|Finalizado con pasos pendientes)\.') {
            $sesionUI.Resumen = $linea
        } elseif ($linea -match '^(Nota:|Sin solicitud de reinicio)') {
            $ui.Nota.Text = $linea
        } elseif ($linea -like 'Informe: *') { $sesionUI.Final = $true }
    }

    function Actualizar-Vista {
        $trabajo = $sesionUI.Trabajo
        $ui.Tiempo.Text = $sesionUI.Reloj.Elapsed.ToString('hh\:mm\:ss')
        $salio = $trabajo.Proceso.HasExited
        try {
            $longitud = (Get-Item -LiteralPath $trabajo.Registro).Length
            if ($salio -or $longitud -ne $sesionUI.Bytes) {
                $lineas = @(Get-Content -LiteralPath $trabajo.Registro -Encoding UTF8)
                while ($sesionUI.Leidas -lt $lineas.Count) {
                    Mostrar-Linea $lineas[$sesionUI.Leidas]
                    $sesionUI.Leidas++
                }
                $sesionUI.Bytes = $longitud
            }
        } catch [IO.IOException] { if (!$salio) { return } }
        if ($sesionUI.EtapaHP -and !$salio) {
            $transcurrido = $sesionUI.Reloj.Elapsed - $sesionUI.EtapaHP.Desde
            if ($transcurrido.TotalSeconds -ge 10) {
                $filas['HP Image Assistant'].Detalle.Text = '{0} · {1:hh\:mm\:ss} en esta etapa' -f $sesionUI.EtapaHP.Text,$transcurrido
            }
        }
        if ($sesionUI.Final -or $salio) {
            $timer.Stop()
            $sesionUI.Reloj.Stop()
            $ui.Volver.Visibility = 'Visible'
            $ui.Titulo.Text = 'Resultado del mantenimiento'
            $ui.Descripcion.Text = if ($sesionUI.Final) { $sesionUI.Resumen } else { 'El proceso se interrumpió. Consulta el informe y motor-error.txt.' }
            foreach ($fila in $filas.Values) {
                $fila.Barra.IsIndeterminate = $false
                if ($fila.Detalle.Text -eq 'En espera') { $fila.Detalle.Text = 'Sin ejecutar' }
            }
        }
    }

    function Comenzar {
        $nombres = @(foreach ($casilla in $ui.Opciones.Children) { if ($casilla.IsChecked) { $catalogo[$casilla.Tag] } })
        if (!$nombres.Count) { return }
        if ($sesionUI.Trabajo) { return }
        try { Mostrar-Trabajo (Iniciar-Trabajo $nombres) }
        catch { $ui.Nota.Text = $_.Exception.Message }
    }

    function Mostrar-Trabajo($trabajo) {
        $sesionUI.Trabajo = $trabajo
        $nombres = $trabajo.Seleccion
        $menu.Altura = $ventana.Height
        $ventana.Height = [Math]::Min((330 + 62 * $nombres.Count), [Windows.SystemParameters]::WorkArea.Height)
        $ui.Planes.Visibility = 'Collapsed'
        $ui.Nota.Text = ''
        $ui.Titulo.Text = 'Mantenimiento en curso'
        $ui.Descripcion.Text = if ($trabajo.Recuperado) { 'Sesión recuperada de este equipo. Estás viendo la selección y el informe originales.' }
        else { 'Puedes cerrar esta ventana. Las tareas continuarán en segundo plano.' }
        foreach ($nombre in $nombres) { Agregar-Fila $nombre }
        $ui.Informe.Visibility = 'Visible'
        $sesionUI.Reloj = [Diagnostics.Stopwatch]::StartNew()
        $timer.Start()
    }

    $timer.Add_Tick({ Actualizar-Vista })
    function Actualizar-Seleccion {
        $cantidad = @($ui.Opciones.Children | Where-Object IsChecked).Count
        $ui.Cantidad.Text = if ($cantidad -eq 1) { '1 seleccionado' } else { "$cantidad seleccionados" }
        $nube = @($ui.Opciones.Children | Where-Object { $_.IsChecked -and $_.Tag -in 'PCTriage','SAP Logon' })
        $ui.AccesoMedios.Visibility = if (!$pase -and $nube.Count -and !(Test-Path -LiteralPath (Join-Path $env:ProgramFiles 'AsistentePC\MediosIntune\v1\ZeroStart-Medios.ps1') -PathType Leaf)) { 'Visible' } else { 'Collapsed' }
        if (!$nube.Count) { $ui.TokenMedios.Clear() }
        $local = @($ui.Opciones.Children | Where-Object { $_.IsChecked -and $_.Tag -in 'SQL','Python 3.15.2','Power BI Desktop' })
        $ui.Medios.Visibility = if ($local.Count) { 'Visible' } else { 'Collapsed' }
        $ui.Instalar.IsEnabled = $cantidad -gt 0
    }
    $subtitulos = @{
        'Office' = 'Microsoft 365 Empresas · x64'
        'SQL' = 'SSMS 18 + Express 2019'
        'Java' = 'JRE 8 · 32 bits'
        'SAP Logon' = 'GUI + Secure Login Client'
        'Python 3.15.2' = '64 bits'
        'Power BI Desktop' = '64 bits'
    }
    foreach ($nombre in $catalogo.Keys) {
        $casilla = [Windows.Controls.CheckBox]::new()
        $casilla.Tag = $nombre
        [Windows.Automation.AutomationProperties]::SetName($casilla,$nombre)
        $panel = [Windows.Controls.StackPanel]::new()
        $titulo = [Windows.Controls.TextBlock]::new()
        $titulo.Text = $nombre
        $titulo.TextWrapping = 'Wrap'
        $titulo.FontWeight = 'SemiBold'
        $null = $panel.Children.Add($titulo)
        if ($subtitulos.ContainsKey($nombre)) {
            $sub = [Windows.Controls.TextBlock]::new()
            $sub.Text = $subtitulos[$nombre]
            $sub.TextWrapping = 'Wrap'
            $sub.FontSize = 11
            $sub.Foreground = '#BFCAD7'
            $null = $panel.Children.Add($sub)
        }
        $casilla.Content = $panel
        $casilla.Add_Checked({ Actualizar-Seleccion })
        $casilla.Add_Unchecked({ Actualizar-Seleccion })
        $null = $ui.Opciones.Children.Add($casilla)
    }
    $ventana.Add_SizeChanged({
        $ui.Opciones.Columns = [Math]::Max(2,[Math]::Min(6,[int][Math]::Floor(($ventana.ActualWidth - 58)/145)))
    })
    $ui.Medios.Tag = if ($env:ASISTENTEPC_INSTALADORES) { $env:ASISTENTEPC_INSTALADORES } else { Join-Path $env:SystemDrive 'SWSetup\sp174326\instaladores-desde-MV' }
    $ui.Medios.ToolTip = $ui.Medios.Tag
    $ui.Medios.Add_Click({
        Add-Type -AssemblyName System.Windows.Forms
        $dialogo = [Windows.Forms.FolderBrowserDialog]::new()
        try {
            $dialogo.Description = 'Selecciona la carpeta con los instaladores de la organización.'
            $dialogo.ShowNewFolderButton = $false
            $dialogo.SelectedPath = $ui.Medios.Tag
            if ($dialogo.ShowDialog() -eq 'OK') { $ui.Medios.Tag = $dialogo.SelectedPath; $ui.Medios.ToolTip = $dialogo.SelectedPath }
        } finally { $dialogo.Dispose() }
    })
    $ui.Volver.Add_Click({
        if ($ui.Volver.Visibility -ne 'Visible') { return }
        $sesionUI.Trabajo.Proceso.Dispose()
        $sesionUI.Trabajo = $null
        $sesionUI.Bytes = -1
        $sesionUI.EtapaHP = $null
        $sesionUI.Leidas = 0
        $sesionUI.Final = $false
        $sesionUI.Resumen = ''
        $sesionUI.Reloj = $null
        $filas.Clear()
        $ui.Tareas.Children.Clear()
        foreach ($casilla in $ui.Opciones.Children) { $casilla.IsChecked = $false }
        $ui.Tiempo.Text = ''
        $ui.Nota.Text = ''
        $ui.Informe.Visibility = 'Collapsed'
        $ui.Volver.Visibility = 'Collapsed'
        $ui.Titulo.Text = $menu.Titulo
        $ui.Descripcion.Text = $menu.Descripcion
        $ui.Planes.Visibility = 'Visible'
        $ventana.Height = $menu.Altura
        $null = $ui.Opciones.Children[0].Focus()
    })
    $ui.GenerarPase.Add_Click({ Start-Process 'https://github.com/W1lm3rf/AsistentePC-medios/actions/workflows/generar-comando.yml' })
    $ui.Instalar.Add_Click({ Comenzar })
    $ui.Informe.Add_Click({ Start-Process notepad.exe -ArgumentList ('"{0}"' -f $sesionUI.Trabajo.Registro) })
    $ventana.Add_Closed({ $timer.Stop() })
    $ventana.Add_ContentRendered({
        if ($sesionUI.Trabajo) { return }
        try {
            $activo = Buscar-TrabajoActivo (Join-Path $env:ProgramFiles 'AsistentePC')
            if ($activo) { Mostrar-Trabajo $activo }
        } catch { $ui.Nota.Text = "No se pudo consultar la sesión anterior: $($_.Exception.Message)" }
    })
    Con-PantallaActiva { $null = $ventana.ShowDialog() }
    }

    if ([Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA') {
        & $aplicacion $PaseZeroStart
    } else {
        $espacio = [runspacefactory]::CreateRunspace()
        $espacio.ApartmentState = 'STA'
        $espacio.ThreadOptions = 'ReuseThread'
        $motorUI = [PowerShell]::Create()
        try {
            $espacio.Open()
            $motorUI.Runspace = $espacio
            $null = $motorUI.AddScript($aplicacion.ToString()).AddArgument($PaseZeroStart).Invoke()
            if ($motorUI.HadErrors) { throw $motorUI.Streams.Error[0] }
        } finally {
            $motorUI.Dispose()
            $espacio.Dispose()
        }
    }
}
