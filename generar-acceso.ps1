[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
& {
    $api = 'https://api.github.com/repos/W1lm3rf/AsistentePC-medios/releases'
    $token = $env:ZEROSTART_TOKEN_GENERADOR
    if (!$token) { $token = $env:ASISTENTEPC_MEDIOS_TOKEN }
    if (!$token -and [IO.File]::Exists('C:\SWSetup\sp174326\llave.txt')) {
        $token = [IO.File]::ReadAllText('C:\SWSetup\sp174326\llave.txt').Trim()
    }
    if (!$token) { throw 'Ejecute el generador en el equipo administrador con acceso al repositorio de medios.' }
    $headers = @{Authorization="Bearer $token";Accept='application/vnd.github+json'}
    $release = Invoke-RestMethod -Uri "$api/tags/v1" -Headers $headers -UserAgent ZeroStart
    $enlaces = [ordered]@{}
    $vence = [datetimeoffset]::MaxValue
    foreach ($nombre in 'PCTriage.msi','SAPGUI_800_6-80006341.Aplicacion.exe','SAPSetupSLC02_4-80001954.1.Complemento.exe') {
        $asset = @($release.assets | Where-Object name -ceq $nombre)
        if ($asset.Count -ne 1) { throw "Falta $nombre en la publicación privada v1." }
        $solicitud = [Net.HttpWebRequest]::Create("$api/assets/$([long]$asset[0].id)?zs=$([guid]::NewGuid())")
        $solicitud.UserAgent = 'ZeroStart'
        $solicitud.Accept = 'application/octet-stream'
        $solicitud.AllowAutoRedirect = $false
        $solicitud.Headers['Authorization'] = $headers.Authorization
        $respuesta = $solicitud.GetResponse()
        try {
            $url = [uri]$respuesta.Headers['Location']
            if ([int]$respuesta.StatusCode -ne 302 -or $url.Scheme -ne 'https' -or $url.Host -ne 'release-assets.githubusercontent.com') { throw "GitHub no emitió un enlace de descarga para $nombre." }
            if ($url.Query -notmatch '(?:[?&])se=([^&]+)') { throw "GitHub no indicó la caducidad de $nombre." }
            $fin = [datetimeoffset]::Parse([uri]::UnescapeDataString($Matches[1]))
            if ($fin -lt $vence) { $vence = $fin }
            $enlaces[$nombre] = $url.AbsoluteUri
        } finally { $respuesta.Dispose() }
    }
    if ($vence -le [datetimeoffset]::UtcNow) { throw 'Los enlaces ya han caducado. Genere otro comando.' }
    $pase = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($enlaces | ConvertTo-Json -Compress)))
    $cmd = "& ([scriptblock]::Create((irm 'https://raw.githubusercontent.com/W1lm3rf/AsistentePC/main/iniciar.ps1?v=1.4.0'))) '$pase'"
    if ($env:GITHUB_ACTIONS -eq 'true') {
        if ($env:GITHUB_REPOSITORY -ne 'W1lm3rf/AsistentePC-medios') { throw 'Use el repositorio privado de medios.' }
        [IO.File]::AppendAllText($env:GITHUB_STEP_SUMMARY, ("Caduca como máximo a las {0:u} (UTC). Copie la línea completa y úsela solo en los equipos autorizados." -f $vence.UtcDateTime) + [Environment]::NewLine + '~~~powershell' + [Environment]::NewLine + $cmd + [Environment]::NewLine + '~~~' + [Environment]::NewLine)
    } else {
        Set-Clipboard -Value $cmd
        Write-Output ("Comando copiado al portapapeles. Descargas autorizadas como máximo hasta {0:HH:mm} (hora local)." -f $vence.LocalDateTime)
    }
}
