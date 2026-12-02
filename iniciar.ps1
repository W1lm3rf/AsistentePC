& {
    $aplicacion = {
    $ErrorActionPreference = 'Stop'

    $version = '1.0.0'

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
            Avance 'Buscando controladores aplicables'
            $informes = Join-Path $Directorio 'InformesHP'
            $null = New-Item -ItemType Directory -Path $informes
            $opciones = '/Operation:Analyze /Category:Drivers /Selection:All /Silent /IgnoreGenericOsError'
            $codigo = Ejecutar $hp ("$opciones /Action:List " + ('/ReportFolder:"{0}"' -f $informes))
            $codigo = Codigo-HP $codigo $informes
            if ($codigo -eq 4096) { Anotar $tarea 'NO APLICA' 'Plataforma no admitida por HP.'; return }
            if ($codigo -eq 256) { $conteo.Total = 0; return }
            if ($codigo -ne 0) { throw "Analisis HP: codigo $codigo. Consulte $informes." }
            $paquetes = [ordered]@{}
            $reporteValido = $false
            foreach ($archivo in Get-ChildItem -LiteralPath $informes -Filter '*.xml' -File) {
                [xml]$xml = Get-Content -LiteralPath $archivo.FullName -Raw
                if (!$xml.SelectSingleNode('/*[local-name()="HPIA"]')) { continue }
                if ($null -eq $xml.HPIA.Recommendations) { continue }
                $reporteValido = $true
                foreach ($rec in $xml.HPIA.Recommendations.Drivers.Recommendation) {
                    $soluciones = @($rec.Solution.Softpaq | Where-Object { $_ })
                    if (!$soluciones.Count) { throw 'HP emitio una recomendacion sin paquete identificable.' }
                    foreach ($sp in $soluciones) {
                        if ([string]$sp.Id -notmatch '^(?:sp)?(\d+)$') { throw 'Identificador de SoftPaq no reconocido.' }
                        $paquetes[$Matches[1]] = $true
                    }
                }
            }
            if (!$reporteValido) { throw "HP no genero un inventario de recomendaciones legible. Consulte $informes." }
            $conteo.Total = $paquetes.Count
            foreach ($id in $paquetes.Keys) {
                Progreso-Paquetes "Procesando sp$id"
                $carpeta = Join-Path $informes "sp$id"
                $null = New-Item -ItemType Directory -Path $carpeta
                $lista = Join-Path $carpeta 'paquete.txt'
                Set-Content -LiteralPath $lista -Value $id -Encoding ASCII
                try {
                    $argsHP = '/SPList:"{0}" /ReportFolder:"{1}"' -f $lista,$carpeta
                    $codigo = Ejecutar $hp "$opciones /Action:Install $argsHP"
                    $codigo = Codigo-HP $codigo $carpeta
                    switch ($codigo) {
                        0    { Anotar $tarea 'OK' "sp$id procesado." }
                        3010 { $estado.Reinicio = $true; Anotar $tarea 'OK' "sp$id requiere reinicio." }
                        3011 { Anotar $tarea 'PENDIENTE' "sp$id requiere instalacion manual." }
                        256  { Anotar $tarea 'OK' "sp$id ya no requiere actualizacion." }
                        default { throw "Codigo HP $codigo. Consulte $carpeta." }
                    }
                } catch { Anotar $tarea 'ERROR' "sp$id - $($_.Exception.Message)" }
                $conteo.Procesados++
                Progreso-Paquetes "sp$id revisado"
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
                $conteo = @{Total=$null; Procesados=0}
                $inicio = $lineas.Count
                try { & $tareas[$tarea] }
                catch { Anotar $tarea 'ERROR' $_.Exception.Message }
                $resultados = $lineas.GetRange($inicio, $lineas.Count - $inicio)
                $fin = if ($resultados -match '^\[ERROR\]') { 'Finalizado con errores' }
                elseif ($resultados -match '^\[PENDIENTE\]') { 'Requiere atencion' }
                elseif ($resultados -match '^\[NO APLICA\]') { 'No aplica' }
                elseif ($conteo.Total -eq 0) { 'Sin actualizaciones pendientes' }
                else { 'Completado' }
                if ($conteo.Total -gt 0) { Progreso-Paquetes $fin } else { Avance $fin }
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

    Add-Type -AssemblyName PresentationFramework
    function Iniciar-Trabajo([int]$opcion) {
        $identidad = [Security.Principal.WindowsIdentity]::GetCurrent()
        if (!([Security.Principal.WindowsPrincipal]::new($identidad)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
            throw 'Abre PowerShell como administrador y vuelve a ejecutar el comando.'
        }
        if (![Environment]::Is64BitProcess) { throw 'Abre PowerShell de 64 bits y vuelve a ejecutar el comando.' }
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
        Set-Content -LiteralPath $registro -Value "AsistentePC v$version. Opcion $opcion. Inicio: $(Get-Date -Format s)" -Encoding UTF8
        $motor = Join-Path $env:windir 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $p = Start-Process $motor -ArgumentList ('-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "{0}" {1}' -f $trabajo,$opcion) -PassThru -WindowStyle Hidden -RedirectStandardError (Join-Path $directorio 'motor-error.txt')
        return @{Proceso=$p; Registro=$registro}
    }

    [xml]$vista = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
 Title="AsistentePC" Width="700" Height="414" MinWidth="420" MinHeight="350" WindowStartupLocation="CenterScreen"
 Background="#F4F7FA" FontFamily="Segoe UI" Foreground="#172D41" UseLayoutRounding="True">
 <Window.Resources>
  <Style TargetType="Button">
   <Setter Property="Cursor" Value="Hand"/><Setter Property="Background" Value="White"/>
   <Setter Property="Foreground" Value="#172D41"/><Setter Property="Padding" Value="18,12"/>
   <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
   <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
    <Border Name="Box" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}" BorderBrush="#CFDCE3" BorderThickness="2" CornerRadius="9">
     <ContentPresenter VerticalAlignment="Center" HorizontalAlignment="{TemplateBinding HorizontalContentAlignment}" RecognizesAccessKey="True"/>
    </Border>
    <ControlTemplate.Triggers>
     <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="#078879"/></Trigger>
     <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="#007C73"/></Trigger>
     <Trigger Property="IsPressed" Value="True"><Setter TargetName="Box" Property="Opacity" Value="0.78"/></Trigger>
    </ControlTemplate.Triggers>
   </ControlTemplate></Setter.Value></Setter>
  </Style>
 </Window.Resources>
 <DockPanel>
  <Border DockPanel.Dock="Top" Padding="26,17" Background="#143546">
   <DockPanel><TextBlock DockPanel.Dock="Right" Name="Tiempo" Foreground="#B9E9DF" VerticalAlignment="Center"/>
    <StackPanel Orientation="Horizontal"><TextBlock FontSize="21" Foreground="#53D2B8" FontWeight="Bold" Text="&gt;_  "/>
     <TextBlock FontSize="21" Foreground="White" FontWeight="SemiBold" Text="AsistentePC"/></StackPanel>
   </DockPanel>
  </Border>
  <ScrollViewer VerticalScrollBarVisibility="Auto">
   <StackPanel Margin="26,20,26,18">
    <TextBlock Name="Titulo" FontSize="27" FontWeight="SemiBold" TextWrapping="Wrap" Text="Mantenimiento del equipo"/>
    <TextBlock Name="Descripcion" Margin="0,4,0,15" Foreground="#425C6D" FontSize="14" TextWrapping="Wrap" Text="Elige una opción para comenzar."/>
    <StackPanel Name="Planes">
     <Button Name="Basico" AutomationProperties.Name="Actualizar equipo" Margin="0,0,0,10"><StackPanel>
      <TextBlock FontSize="18" FontWeight="SemiBold" Text="Actualizar equipo"/>
      <TextBlock Margin="0,4,0,0" TextWrapping="Wrap" Text="Controladores HP y Windows Update"/>
     </StackPanel></Button>
     <Button Name="Completo" Background="#E5F5F0" AutomationProperties.Name="Actualizar e instalar aplicaciones OMS"><StackPanel>
      <TextBlock FontSize="18" FontWeight="SemiBold" TextWrapping="Wrap" Text="Actualizar e instalar aplicaciones OMS"/>
      <TextBlock Margin="0,4,0,0" TextWrapping="Wrap" Text="Controladores HP, Windows Update, WHO Anthro y WHO AnthroPlus"/>
     </StackPanel></Button>
    </StackPanel>
    <StackPanel Name="Tareas"/>
    <TextBlock Name="Nota" Margin="0,12,0,8" FontSize="14" FontWeight="SemiBold" TextWrapping="Wrap"/>
    <Button Name="Informe" Visibility="Collapsed" HorizontalAlignment="Left" Content="Abrir informe"/>
   </StackPanel>
  </ScrollViewer>
 </DockPanel>
</Window>
'@
    $ventana = [Windows.Markup.XamlReader]::Load([Xml.XmlNodeReader]::new($vista))
    $ventana.Title = "AsistentePC v$version"
    $ui = @{}
    foreach ($nombre in 'Titulo','Descripcion','Planes','Basico','Completo','Tareas','Tiempo','Nota','Informe') {
        $ui[$nombre] = $ventana.FindName($nombre)
    }
    $filas = @{}
    $sesionUI = @{Trabajo=$null; Leidas=0; Reloj=$null; Resumen=''; Final=$false}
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
        $detalle.Foreground = '#455D70'
        $barra = [Windows.Controls.ProgressBar]::new()
        $barra.Height = 4
        $barra.Margin = '0,5,0,0'
        $barra.Foreground = '#087F70'
        $barra.Background = '#D8E3E8'
        foreach ($control in $etiqueta,$detalle,$barra) { $null = $panel.Children.Add($control) }
        $null = $ui.Tareas.Children.Add($panel)
        $filas[$nombre] = @{Detalle=$detalle; Barra=$barra; Aviso=''}
    }

    function Mostrar-Linea($linea) {
        if ($linea -match '^\[(ERROR|PENDIENTE|NO APLICA)\] (.+?) - (.+)$' -and $filas.ContainsKey($Matches[2])) {
            $fila = $filas[$Matches[2]]
            $fila.Aviso = $Matches[3]
            $fila.Detalle.Text = "$($Matches[1]): $($fila.Aviso)"
            $fila.Detalle.Foreground = '#98440E'
        } elseif ($linea -match '^(.+?) -> (.+)$' -and $filas.ContainsKey($Matches[1])) {
            $fila = $filas[$Matches[1]]
            $detalle = $Matches[2]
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
        try { $lineas = @(Get-Content -LiteralPath $trabajo.Registro -Encoding UTF8 -ErrorAction Stop) }
        catch [IO.IOException] { if (!$salio) { return }; $lineas = @() }
        while ($sesionUI.Leidas -lt $lineas.Count) {
            Mostrar-Linea $lineas[$sesionUI.Leidas]
            $sesionUI.Leidas++
        }
        if ($sesionUI.Final -or $salio) {
            $timer.Stop()
            $ui.Titulo.Text = 'Resultado del mantenimiento'
            $ui.Descripcion.Text = if ($sesionUI.Final) { $sesionUI.Resumen } else { 'El proceso se interrumpió. Consulta el informe y motor-error.txt.' }
            foreach ($fila in $filas.Values) {
                $fila.Barra.IsIndeterminate = $false
                if ($fila.Detalle.Text -eq 'En espera') { $fila.Detalle.Text = 'Sin ejecutar' }
            }
        }
    }

    function Comenzar($opcion) {
        if ($sesionUI.Trabajo) { return }
        try { $sesionUI.Trabajo = Iniciar-Trabajo $opcion }
        catch { $ui.Nota.Text = $_.Exception.Message; return }
        $ventana.Height = [Math]::Min($(if ($opcion -eq 2) { 610 } else { 485 }), [Windows.SystemParameters]::WorkArea.Height)
        $ui.Planes.Visibility = 'Collapsed'
        $ui.Nota.Text = ''
        $ui.Titulo.Text = 'Mantenimiento en curso'
        $ui.Descripcion.Text = 'Puedes cerrar esta ventana. Las tareas continuarán en segundo plano.'
        $nombres = @('HP Image Assistant','Windows Update')
        if ($opcion -eq 2) { $nombres += 'WHO Anthro','WHO AnthroPlus' }
        foreach ($nombre in $nombres) { Agregar-Fila $nombre }
        $ui.Informe.Visibility = 'Visible'
        $sesionUI.Reloj = [Diagnostics.Stopwatch]::StartNew()
        $timer.Start()
    }

    $timer.Add_Tick({ Actualizar-Vista })
    $ui.Basico.Add_Click({ Comenzar 1 })
    $ui.Completo.Add_Click({ Comenzar 2 })
    $ui.Informe.Add_Click({ Start-Process notepad.exe -ArgumentList ('"{0}"' -f $sesionUI.Trabajo.Registro) })
    $ventana.Add_Closed({ $timer.Stop() })
    $null = $ventana.ShowDialog()
    }

    if ([Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA') {
        & $aplicacion
    } else {
        $espacio = [runspacefactory]::CreateRunspace()
        $espacio.ApartmentState = 'STA'
        $espacio.ThreadOptions = 'ReuseThread'
        $motorUI = [PowerShell]::Create()
        try {
            $espacio.Open()
            $motorUI.Runspace = $espacio
            $null = $motorUI.AddScript($aplicacion.ToString()).Invoke()
            if ($motorUI.HadErrors) { throw $motorUI.Streams.Error[0] }
        } finally {
            $motorUI.Dispose()
            $espacio.Dispose()
        }
    }
}
