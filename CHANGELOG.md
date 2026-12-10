# Historial de ZeroStart

## 1.5.4 · 10 de diciembre de 2026

- La selección del técnico inicia directamente la instalación de las aplicaciones. Se conservan la protección de la instancia SQL predeterminada, la compatibilidad de ediciones de Office y la confirmación posterior a la instalación.
- Los medios en rutas UNC se copian individualmente con Robocopy, E/S sin búfer y dos reintentos. El informe registra bytes, tiempo de copia, tiempo de comprobación SHA-256 y duración de los procesos ejecutados.
- Los instaladores temporales de Anthro, Office y HP se descargan en la carpeta de paquetes de la ejecución para su limpieza al finalizar.

## 1.5.3 · 10 de diciembre de 2026

- Las aplicaciones seleccionadas se instalan antes del mantenimiento de HP y Windows Update. SAP y SQL conservan el orden de sus dependencias.
- HP Image Assistant 5.3.7 obtiene las recomendaciones de todas las categorías, incluidos accesorios, en una sola consulta. Se elimina la espera aleatoria de hasta 20 segundos.
- La copia de medios empieza directamente. ZeroStart consulta la disponibilidad de la carpeta cuando falta el origen y verifica el SHA-256 de la copia antes de instalar.

## 1.5.2 · 9 de diciembre de 2026

- PCTriage, SAP GUI y SAP Secure Login Client se copian desde `\\ntarchivos\Soporte Mesa de Servicios\ALISTAMIENTO\Kit_Perfilamiento_Windows\Instaladores`. La cuenta de Windows que ejecuta ZeroStart debe tener acceso de lectura. Cada copia local se verifica por SHA-256 antes de ejecutar el instalador.
- El técnico marca PCTriage o SAP Logon y pulsa «Instalar». Para usar otra ubicación, configura `ASISTENTEPC_MEDIOS_PRIVADOS`. SQL, Python y Power BI conservan su búsqueda de medios opcionales mediante `ASISTENTEPC_INSTALADORES`.
- Se retiran el selector de carpetas, la integración con Intune y el acceso de ZeroStart al repositorio privado de GitHub.

## 1.4.2 · 9 de diciembre de 2026

- El menú de los equipos de destino permite pegar el pase del lote y ya no ofrece abrir una sesión en GitHub. El técnico genera un pase en su propio equipo y lo reutiliza hasta su vencimiento.

## 1.4.1 · 9 de diciembre de 2026

- Dirección estable de inicio: `irm https://w1lm3rf.github.io/AsistentePC/ | iex`. Abre la versión publicada en GitHub.
- La selección de SAP o PCTriage permite abrir el generador privado y pegar su comando en la ventana. ZeroStart extrae el pase, comprueba su caducidad y conserva la opción de usar la llave ya configurada.

## 1.4.0 · 9 de diciembre de 2026

- Acceso temporal a PCTriage y SAP desde GitHub. El administrador genera un comando para el grupo de equipos, con enlaces de descarga de los tres paquetes y sin un token de cuenta en los dispositivos. ZeroStart verifica el SHA-256 de cada descarga seleccionada.

## 1.3.0 · 9 de diciembre de 2026

- Los equipos administrados pueden recibir ZeroStart Medios v1 desde Intune. Para PCTriage y SAP, ZeroStart prioriza esos instaladores y verifica la copia por SHA-256 antes de ejecutarla. El paquete de Intune prepara los medios y las casillas siguen controlando qué aplicaciones se instalan.

## 1.2.5 · 9 de diciembre de 2026

- ZeroStart solicita a Windows mantener activos el equipo y la pantalla mientras la ventana está abierta o se ejecuta el mantenimiento en segundo plano.
- PCTriage y SAP admiten el token del archivo local `C:\SWSetup\sp174326\llave.txt`. Se da prioridad al token introducido en el menú y después a la variable ASISTENTEPC_MEDIOS_TOKEN.

## 1.2.4 · 4 de diciembre de 2026

- Al volver a abrir ZeroStart se recupera el mantenimiento activo del equipo con su selección y su informe. Dos ventanas coordinan el inicio para evitar instalaciones duplicadas. El bloqueo de ejecución reintenta conflictos transitorios y comunica el código de Windows si persisten.

## 1.2.3 · 4 de diciembre de 2026

- HPIA descarga y extrae los paquetes en carpetas locales de cada ejecución. Los inicios se distribuyen en una ventana de 20 segundos. Los controladores o aplicaciones consecutivos de una misma categoría se envían a HP en grupos de hasta cuatro. BIOS, firmware y accesorios se procesan individualmente.
- Durante una operación de HP se muestra el tiempo de espera por etapa. El informe se vuelve a leer solo cuando cambia o el proceso termina. Los registros técnicos de HP quedan junto al informe de esa ejecución.

## 1.2.2 · 4 de diciembre de 2026

- La opción «Actualizaciones HP y Windows Update» incluye BIOS, firmware, controladores, software y accesorios recomendados por HP. El progreso cuenta paquetes únicos y el informe distingue los que requieren intervención o reinicio.

## 1.2.1 · 4 de diciembre de 2026

- Nueva identidad ZeroStart · Edición Forja, con tarjetas oscuras y acentos verde esmeralda en la selección y el progreso.

## 1.2.0 · 3 de diciembre de 2026

- PCTriage, SAP GUI y SAP Secure Login Client se descargan de la publicación privada v1 de W1lm3rf/AsistentePC-medios. Cada archivo se verifica por SHA-256 y se elimina tras el intento de instalación. SAP GUI se instala primero.
- Al seleccionar PCTriage o SAP, el menú admite un token de GitHub con permiso de lectura de contenido sobre ese repositorio. También admite la variable ASISTENTEPC_MEDIOS_TOKEN para equipos preparados. La aplicación no guarda el token en el informe ni en disco.
- SQL Express 2019 solicita el medio Core x64 en inglés y lo instala en MSSQLSERVER después de SSMS 18. Si el motor falla, el informe incluye el código hexadecimal y los registros nuevos que haya generado SQL Setup.

## 1.1.2 · 3 de diciembre de 2026

- WHO Anthro y AnthroPlus pasan directamente a la descarga e instalación en los equipos preparados. Se elimina la comprobación y activación automática de .NET Framework 3.5.
- La detección de programas ya instalados lee únicamente el nombre desde el registro de Windows.

## 1.1.1 · 3 de diciembre de 2026

- El resultado se muestra en la ventana principal y se guarda en el informe. Se elimina el aviso emergente de finalización.
- Al terminar aparece «Volver al menú» junto a «Abrir informe». La nueva selección empieza con las casillas vacías y conserva la carpeta de instaladores elegida.

## 1.1.0 · 3 de diciembre de 2026

- Selector de doce casillas, inicialmente vacías. «Instalar» ejecuta únicamente las opciones marcadas. HP y Windows Update comparten una casilla, igual que WHO Anthro y AnthroPlus.
- Office instala Microsoft 365 Apps para empresas en español de 64 bits mediante ODT. Si detecta otra edición Click-to-Run, solicita revisión. Webex, Zoom, Firefox y Java JRE 8 de 32 bits utilizan WinGet.
- SQL instala SSMS 18 y después SQL Server Express 2019 (motor x64) en la instancia predeterminada `MSSQLSERVER`. Usa autenticación de Windows y concede administración SQL a la cuenta que ejecuta la instalación. Una instancia predeterminada distinta se informa como ocupada. Un error o reinicio pendiente de SSMS aplaza la instalación del motor.
- PCTriage y SAP usan los instaladores locales verificados por SHA-256. SAP ejecuta GUI y después Secure Login Client. Python 3.15.2 y Power BI Desktop dan prioridad a los paquetes locales y recurren a WinGet cuando faltan.
- La carpeta inicial es `C:\SWSetup\sp174326\instaladores-desde-MV` en equipos con Windows en C:. Para otra ubicación, usa «Carpeta de instaladores…» o define `ASISTENTEPC_INSTALADORES`. En equipos sin los medios privados, PCTriage y SAP indican qué archivo falta. Los instaladores de terceros no se distribuyen en este repositorio.

## 1.0.0 · 1 de diciembre de 2026

Primera versión numerada. La ventana y el informe de cada ejecución muestran la versión.

- HP Image Assistant obtiene las recomendaciones para el equipo. Cada SoftPaq de controladores cuenta una vez, incluso si HP lo recomienda para varios dispositivos.
- Windows Update cuenta las actualizaciones de la búsqueda actual. Descargar e instalar una misma actualización cuenta como un elemento.
- El indicador muestra elementos procesados sobre elementos detectados. El resultado distingue errores, intervención manual y reinicio pendiente. Si un reinicio interrumpe el trabajo, el contador conserva lo alcanzado.

## Etapas anteriores

| Revisión | Cambio |
| --- | --- |
| [747950c](https://github.com/W1lm3rf/AsistentePC/commit/747950c6b271e6944910de4fe0e36e40fc7eb53a) | Menú de PowerShell con mantenimiento de HP y Windows e instalación opcional de WHO Anthro y AnthroPlus. |
| [ff8d6c6](https://github.com/W1lm3rf/AsistentePC/commit/ff8d6c64fb1129fd87116f2796002cbe15a397e8) | Seguimiento por etapas en la consola. |
| [7bc6715](https://github.com/W1lm3rf/AsistentePC/commit/7bc6715e28e7c4ecb49554e5d2259f9d2526e23c) | Ventana con botones, barras por tarea y acceso al informe. |
