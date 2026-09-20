# SonyHeadphonesMac — Fase 7

App de menú (menu bar) para macOS que detecta la conexión/desconexión de un
Sony WH-1000XM5 por Bluetooth, muestra un HUD animado de "conectado" al
estilo AirPods (y el mismo modelo 3D, a menor tamaño, dentro del propio
menú), controla su volumen y muestra su **nivel de batería**, y controla
(en el menú de producción, no solo debug) el **modo de cancelación de
ruido** (Off / Ambiente / Cancelación) y el **ecualizador** (9 presets de
fábrica + 3 slots personalizados con 6 bandas cada uno) vía el protocolo
propietario de Sony sobre RFCOMM. También incluye una sección de **radio
por internet** (estaciones aleatorias vía la API gratuita Radio Browser),
independiente de si el audífono está conectado. La app se registra sola
como login item al primer arranque, por lo que una vez instalada/corrida
una vez, se inicia sola en cada sesión y detecta el audífono sin ninguna
acción del usuario.

El protocolo de Sony no es público — se reconstruyó mediante ingeniería
inversa (captura de tráfico real con Android + `adb` + `tshark`, más
pruebas directas contra hardware) y está documentado en detalle, incluyendo
un error de mapeo que se cometió con ANC y cómo se detectó y corrigió, en
la sección ["Protocolo Sony"](#protocolo-sony).

![Demo del menú](docs/demo.gif)

## Instalar (usuario final, sin Xcode)

```sh
brew tap DavidTrujillo123/sony-controller-macos
brew trust --tap DavidTrujillo123/sony-controller-macos   # tap no oficial, hay que confiar en él una vez
brew install --cask sony-controller-macos
```

La app no está notarizada (no hay cuenta de Apple Developer detrás), así
que Gatekeeper podría marcarla como de "desarrollador no identificado". El
Cask ya se encarga de quitar el atributo de cuarentena tras instalar, por
lo que en general abre sin aviso. Si aun así macOS se queja, click derecho
→ Abrir la primera vez.

Para desinstalar: `brew uninstall --cask sony-controller-macos`.

## Desarrollo — requisitos

- macOS 13+ (probado en macOS 26.5)
- Xcode 15+ (probado con Xcode 26.5 / Swift 6.3)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) para regenerar el `.xcodeproj` a partir de `project.yml`
  (instalado vía `brew install xcodegen`)

## Generar y abrir el proyecto

```sh
cd /Users/david/work/projects/SonyHeadphonesMac
xcodegen generate
open SonyHeadphonesMac.xcodeproj
```

El `.xcodeproj` está generado y no debería editarse a mano: cualquier cambio
de configuración va en `project.yml`, y luego se corre `xcodegen generate`
de nuevo.

## Compilar y correr tests por línea de comandos

```sh
xcodebuild -project SonyHeadphonesMac.xcodeproj -scheme SonyHeadphonesMac -destination 'platform=macOS' build
xcodebuild -project SonyHeadphonesMac.xcodeproj -scheme SonyHeadphonesMac -destination 'platform=macOS' test
```

## Publicar un release nuevo

```sh
scripts/release.sh 0.2.0
```

Compila Release, firma ad-hoc, empaqueta el `.app`, sube el zip como
GitHub Release, y actualiza el Cask en el tap
(`DavidTrujillo123/homebrew-sony-controller-macos`) con la versión y el
sha256 nuevos. Requiere `gh` autenticado y un checkout del tap en
`../homebrew-sony-controller-macos` (se clona solo si no existe).

144 tests unitarios, todos corriendo sin hardware Bluetooth/audio real (ver más abajo).

## Ver el HUD 3D sin tener los audífonos a mano

Hay dos formas de disparar el HUD manualmente, sin depender de una conexión
Bluetooth real (solo en builds Debug):

- **Desde el menú**: clic en el ícono de la barra de menú → "Mostrar HUD de prueba".
- **Desde terminal**, lanzando el binario con un flag (útil para verificar
  rápido tras cada cambio, sin clicks):

  ```sh
  APP=$(find ~/Library/Developer/Xcode/DerivedData -maxdepth 1 -iname "SonyHeadphonesMac-*")/Build/Products/Debug/SonyHeadphonesMac.app
  "$APP/Contents/MacOS/SonyHeadphonesMac" --preview-hud
  ```

  Esto muestra el HUD con el modelo 3D ~0.5s después de arrancar.

## Sondear el protocolo Sony sin abrir el menú

Con el WH-1000XM5 conectado, lanza el binario con:

```sh
APP=$(find ~/Library/Developer/Xcode/DerivedData -maxdepth 1 -iname "SonyHeadphonesMac-*")/Build/Products/Debug/SonyHeadphonesMac.app
"$APP/Contents/MacOS/SonyHeadphonesMac" --probe-sony-protocol
```

Esto conecta el canal RFCOMM, envía el handshake inicial y las peticiones
de batería/estado ANC, y **muestra cada byte enviado y recibido en la
terminal** (prefijo `[SonyProtocol]`). Es la forma más directa de ver si
el protocolo responde algo coherente o no. También puedes dispararlo desde
el menú → "Sondear protocolo Sony (debug)" (requiere estar conectado), que
además muestra el log dentro del propio menú.

## Arquitectura

```
Sources/SonyHeadphonesMac/
  Bluetooth/
    BluetoothDeviceInfo.swift          — struct de datos (nombre, dirección)
    SonyDeviceMatcher.swift            — lógica pura: ¿este nombre es un WH-1000XM5?
    BluetoothConnectionWatching.swift  — protocolo (permite inyectar un fake en tests)
    IOBluetoothConnectionWatcher.swift — implementación real con IOBluetooth
  State/
    HeadphoneConnectionState.swift     — enum de estado (disconnected / connected)
    HeadphoneStateStore.swift          — ObservableObject: traduce eventos del watcher a estado
    VolumeController.swift             — ObservableObject: liga conexión ↔ volumen, con reintento de lookup
  UI/
    ConnectionHUDView.swift            — vista SwiftUI del HUD animado
    HUDWindowController.swift          — NSPanel borderless/non-activating que aloja el HUD
    MenuBarContentView.swift           — contenido del menú de la barra de estado
    NoiseControlView.swift             — control segmentado de ANC (estilo Control Center)
    EqualizerControlView.swift         — picker de presets + 6 sliders de banda para slots personalizados
  App/
    AppDelegate.swift                  — conecta store ↔ HUD, arranca/detiene el watcher y el login item
    SonyHeadphonesMacApp.swift         — punto de entrada (MenuBarExtra)
    LoginItemStatus.swift              — enum de estado del login item
    LoginItemDecision.swift            — lógica pura: ¿hace falta registrar?
    LoginItemRegistering.swift         — protocolo (permite inyectar un fake en tests)
    SMAppServiceLoginItem.swift        — implementación real con ServiceManagement
    LoginItemController.swift          — ObservableObject: expone isEnabled y toggle()
  Audio/
    SonyAudioDeviceLocating.swift      — protocolo: encontrar el AudioDeviceID del WH-1000XM5
    CoreAudioSonyDeviceLocator.swift   — implementación real (enumera dispositivos CoreAudio)
    AudioVolumeControlling.swift       — protocolo: leer/escribir/observar volumen
    CoreAudioVolumeService.swift       — implementación real (virtual master volume)
  SonyProtocol/
    SonyPacket.swift                   — struct: paquete decodificado (dataType, seq, payload)
    SonyPacketCodec.swift              — framing puro: delimitadores/escape/checksum (alta confianza)
    SonyCommand.swift                  — opcodes de ANC y EQ, confirmados contra hardware/capturas reales
    SonyNoiseCancellingMode.swift      — enum de los 3 modos ANC
    SonyEqualizerSlot.swift            — enum de los 12 slots de EQ + sus curvas de fábrica
    SonyEqualizerBands.swift           — struct de 6 valores de banda (0-20, clamped)
    SonyEqualizerState.swift           — struct: slot activo + sus bandas actuales
    SonyRFCOMMChannelConnecting.swift  — protocolo (permite inyectar un fake en tests)
    IOBluetoothSonyChannel.swift       — implementación real: SDP query + IOBluetoothRFCOMMChannel
    SonyDeviceProtocolClient.swift     — orquestador: sesión reutilizable + handshake + confirmación + log de bytes crudos
  Spotify/
    SpotifyPlaybackState.swift         — struct de datos (estado, canción, artista, álbum, posición, duración)
    SpotifyClient.swift                — protocolo (permite inyectar un fake en tests)
    AppleScriptSpotifyClient.swift     — implementación real: AppleScript contra la app de escritorio
    SpotifyController.swift            — ObservableObject: sondeo adaptativo + posición interpolada localmente
  Radio/
    RadioStation.swift                 — struct de datos (nombre, país, URL del stream)
    RadioStationProviding.swift        — protocolo (permite inyectar un fake en tests)
    RadioBrowserClient.swift           — implementación real: API gratuita radio-browser.info
    RadioAudioPlaying.swift            — protocolo de reproducción (permite inyectar un fake en tests)
    AVPlayerRadioAudioPlayer.swift     — implementación real con AVPlayer
    RadioController.swift              — ObservableObject: fetch/play + historial simple de ida/vuelta
  Battery/
    SonyBatteryLevelProviding.swift     — protocolo (permite inyectar un fake en tests)
    IOBluetoothBatteryLevelReader.swift — implementación real: selector privado de IOBluetoothDevice
    BatteryLevelController.swift        — ObservableObject: refresco periódico + tratamiento del 0 "todavía no sincronizado"

Resources/
  Sony_WH-1000XM5.usdz                 — modelo 3D (ver CREDITS.md)

Tests/SonyHeadphonesMacTests/
  SonyDeviceMatcherTests.swift
  FakeBluetoothConnectionWatcher.swift
  HeadphoneStateStoreTests.swift
  HUDWindowControllerTests.swift
  LoginItemDecisionTests.swift
  FakeLoginItemRegistering.swift
  LoginItemControllerTests.swift
  Model3DFittingTests.swift
  HeadphoneModel3DResourceTests.swift
  FakeSonyAudioDeviceLocating.swift
  FakeAudioVolumeControlling.swift
  VolumeControllerTests.swift
  SonyPacketCodecTests.swift
  FakeSonyRFCOMMChannel.swift
  SonyDeviceProtocolClientTests.swift
  SonyCommandTests.swift
  SonyEqualizerTests.swift
  RadioBrowserClientTests.swift
  FakeRadioStationProviding.swift
  FakeRadioAudioPlaying.swift
  RadioControllerTests.swift
  FakeSonyBatteryLevelProviding.swift
  BatteryLevelControllerTests.swift
  FakeSpotifyClient.swift
  SpotifyControllerTests.swift
```

Toda la lógica de negocio (matching de dispositivo, máquina de estados,
decisión de registro como login item) está detrás de protocolos, por lo que
se testea sin Bluetooth real y sin tocar el registro real de login items.
Las capas que sí tocan sistemas externos —`IOBluetoothConnectionWatcher`
(Bluetooth), `SMAppServiceLoginItem` (ServiceManagement),
`CoreAudioSonyDeviceLocator`/`CoreAudioVolumeService` (CoreAudio) e
`IOBluetoothSonyChannel` (RFCOMM)— no tienen tests automatizados porque
requieren hardware/daemon real; se validan con el checklist manual de
abajo. Toda la orquestación alrededor sí está cubierta con fakes
inyectados: `VolumeController` (reintentos de lookup, clamping 0–1,
desconexión, cambios externos de volumen), `SonyDeviceProtocolClient`
(orden de handshake→batería→ANC, números de secuencia, reensamblado de
frames fragmentados, manejo de frames corruptos, desconexión, reutilización
de sesión y su reintento automático), `BatteryLevelController` (el
tratamiento del `0` "todavía no sincronizado", lecturas fallidas que no
borran el nivel) y `SpotifyController` (interpolación de la posición,
actualización optimista de los comandos, seek con clamping, ritmo de
sondeo según el menú esté abierto o no). El framing
del protocolo Sony (`SonyPacketCodec`) tiene tests exhaustivos de
round-trip, incluyendo bytes que colisionan con los delimitadores. El
modelo 3D también tiene cobertura automatizada: la normalización
(centrado/escala) se testea con matemática pura en `Model3DFittingTests`,
y `HeadphoneModel3DResourceTests` confirma que el `.usdz` está
correctamente empaquetado y que SceneKit puede parsearlo — lo único que
queda fuera de CI es la verificación visual del render en sí.

## Protocolo Sony

`SonyCommand.swift` implementa lectura y **escritura** del modo de
cancelación de ruido. Probado en vivo contra un WH-1000XM5 real el
2026-07-29, incluyendo cambio real de modo confirmado por el usuario en
los 3 estados.

### Confirmado contra hardware real

- **Canal correcto**: el servicio RFCOMM llamado **"Serial HPC"** (no el
  primero que aparece en el SDP, ni "GSOUND_BT_CONTROL", ni "Airoha_APP" —
  se probaron los tres y solo "Serial HPC" responde). `IOBluetoothSonyChannel`
  ya lo prioriza por defecto.
- **Framing** (`SonyPacketCodec`): confirmado bidireccionalmente — los
  checksums de las respuestas reales del dispositivo validan correctamente
  con nuestra implementación, incluyendo un caso real de byte-stuffing
  (checksum `0x3c` escapado como `3d 01`).
- **Handshake**: el dispositivo responde a nuestro paquete init
  (`dataType=0x00`, payload vacío) con `dataType=0x01, seq=0, payload=[]`.
- **ACK**: el dispositivo retransmite sus propios paquetes cada ~1s si no
  se confirman. `SonyDeviceProtocolClient` responde con un ack
  (`dataType=0x01`, mismo número de secuencia, payload vacío) a todo lo que
  recibe que no sea ya un ack.
- **Campo de cancelación de ruido**: field ID `0x17`, con cuatro opcodes
  consecutivos — `0x66` GET, `0x67` GET-response, `0x68` SET, `0x69`
  SET-response — confirmado tanto contra una captura real del tráfico de
  la app oficial de Android como contra pruebas directas de lectura/escritura.
  El valor (5 bytes) por modo:

  | Valor | Modo |
  |---|---|
  | `01 00 00 01 14` | Off |
  | `01 01 01 01 14` | Ambiente |
  | `01 01 00 01 14` | Cancelación de Ruido |

  `SonyCommand.noiseCancellingModeValue(for:)` / `decodeNoiseCancellingMode(from:)`
  encapsulan esta tabla; `setNoiseCancellingModePayload(_:)` arma el
  comando SET completo.

### Cómo se llegó a esos valores (por si hay que recalibrar en otro modelo)

1. **Captura real del tráfico de la app oficial**: con "Bluetooth HCI
   snoop log" activado en un Android (Ajustes → Opciones de desarrollador
   → actívalo, o `adb shell settings put global bluetooth_btsnoop_default_mode full`
   + reiniciar Bluetooth), se usó la app "Sony | Headphones Connect" para
   cambiar de modo un par de veces, se extrajo el log con
   `adb bugreport` (contiene `FS/data/log/bt/btsnoop_hci.log`), y se
   analizó con `tshark -r btsnoop_hci.log -Y "btrfcomm.channel==9 && btrfcomm.len>0" -T fields -e frame.number -e frame.time_relative -e frame.p2p_dir -e data.data`.
   Esto confirmó el canal, el framing, y la existencia del patrón de
   opcodes GET/GET-response/SET/SET-response para el campo `0x17` — pero
   **no** el mapeo exacto valor→modo, porque no se sabía con certeza en
   qué modo empezó el ciclo capturado.
2. **Primer intento de mapeo (con error)**: se asumió que el ciclo del
   botón físico empezaba en NC (orden de fábrica NC→Ambiente→Off), lo cual
   resultó **incorrecto** — Off y Ambiente quedaron intercambiados.
3. **Cómo se detectó el error**: en vez de seguir confiando en el orden
   asumido, se hicieron **lecturas GET puras** (sin escribir nada) mientras
   el usuario confirmaba explícitamente y con certeza en qué modo físico
   estaba en ese instante ("modo ambiente 100%", luego cambió el modo con
   el botón físico y confirmó "modo off", luego "noise cancelling"). Cada
   lectura se contrastó directamente contra la confirmación del usuario,
   sin ningún comando de escritura de por medio — eso fue lo que expuso la
   contradicción y permitió corregir la tabla.
4. **Validación final**: con la tabla corregida, se repitió una prueba de
   escritura real (`--set-anc-ambient`) y el usuario confirmó
   auditivamente que el modo cambió correctamente.

Moraleja para recalibrar en otro modelo/firmware: **las lecturas GET
puras, contrastadas con una confirmación física explícita del usuario en
el momento exacto de la lectura, son la única fuente confiable** — cualquier
mapeo derivado de "orden asumido del ciclo del botón" o de confirmaciones
después de un comando de escritura (que podría no haber funcionado) debe
tratarse con sospecha hasta verificarse así.

### Latencia de un cambio de modo

Un cambio de ANC o EQ tardaba ~1.5-2s (y ~2.3s el de EQ). Casi nada de eso
era el protocolo: era **reconectar**. Cada acción abría una conexión RFCOMM
nueva y la cerraba ~2s después, así que cada una volvía a pagar la secuencia
completa: cierre del canal anterior (0.5s de espera para que la pila
Bluetooth lo suelte de verdad) + SDP query + apertura del canal + handshake
de 3 frames + una espera fija antes del primer comando. El comando en sí es
un round trip.

Dos cambios, y el orden importa porque el primero es el que manda:

1. **La sesión se reutiliza** (`SonyDeviceProtocolClient.runWithSession`).
   Si el canal ya está abierto y con handshake hecho contra ese mismo
   dispositivo, la acción se salta SDP, apertura, handshake y espera, y
   sale directo. El canal se cierra por inactividad (2 min) en vez de a los
   2s de cada comando, que es lo que garantizaba que *ninguna* acción
   pudiera aprovechar la anterior. La segunda acción en adelante —o sea, el
   caso normal: el menú abierto y el usuario probando modos— cuesta un
   round trip.
2. **La espera previa al comando pasó de ser fija a ser un techo**
   (`waitForDeviceReply`). Los 800ms calibrados contra hardware real siguen
   ahí, pero como límite: si el audífono ya contestó el handshake, no hay
   nada que esperar y se continúa. Esto es más seguro que simplemente
   bajar el número (400ms falló 1 de cada 4 veces en la calibración de
   2026-07-30) porque no adivina: espera evidencia de que el dispositivo
   está al día, y solo cae en los 800ms si no dice nada.

Medido contra el WH-1000XM5 real (2026-08-03, `--anc-cycle-test`, del
"Pidiendo X…" a la confirmación del audífono), con la sesión ya caliente:

| Cambio            | Antes    | Ahora  |
|-------------------|----------|--------|
| `off`             | ~1.5-1.6s | 54 ms |
| `ambientSound`    | ~1.5-1.6s | 42 ms |
| `noiseCancelling` | ~1.5-1.6s | 43 ms |
| `off`             | ~1.5-1.6s | 49 ms |

4/4 aplicaron al primer intento. El primer cambio tras conectar (o tras el
cierre por inactividad) sigue costando la conexión en frío — eso no se
puede evitar, solo dejar de pagarlo en cada acción.

El riesgo que introduce mantener el canal abierto es que un canal RFCOMM
puede morirse sin que `rfcommChannelClosed` llegue nunca, con lo cual
parece vivo pero se traga todo lo que se le escriba. Por eso una sesión
reutilizada usa un timeout de confirmación mucho más corto (2.5s en vez de
6s) y, si vence, la app **cierra la sesión y reintenta el mismo comando en
frío una sola vez**, sin que el usuario se entere. El reintento ya no tiene
sesión que reutilizar, así que no puede entrar en bucle.

Efecto secundario que también se arregló: `rfcommChannelClosed` ahora
verifica que el canal que se cerró sea el que la app está usando. Tanto un
`disconnect()` explícito como el cierre previo a una reconexión entregan ese
callback para un canal ya descartado, y podía llegar *después* de que un
canal nuevo estuviera abierto — anulándolo silenciosamente.

### Sin resolver

- **Batería**: `batteryLevelRequestPayload` (`[0x02, 0x02]`) no obtiene
  respuesta, probado varias veces en aislamiento, y no aparece como un
  campo reconocible en la captura de Android tampoco — se abandonó esta
  vía. **Resuelto por otro camino**: ver "Batería" más abajo — no hizo
  falta el protocolo propietario para nada.
- El campo `0xc9,0x01` (opcodes `0xc8`/`0xc9`) resultó ser una lista de
  opciones configurables para el botón personalizado (se vieron los
  strings `"opNC"`, `"opASM"`, `"opNCASMOff"`, `"keyCustomBtn"`) — no es
  útil para leer el estado en vivo, se investigó y se descartó.

## Ecualizador (confirmado)

Campo `0x00`, mismo esquema de opcodes que ANC pero con una particularidad:
el opcode `0x58` está sobrecargado según el largo del payload.

- **`0x56` / `0x57`** (get / get-response, sin parámetros): "¿qué slot está
  activo ahora mismo, y con qué bandas?" — `57 00 <slot> 06 <6 bandas>`.
  Esta es la confirmación real de que una escritura se aplicó.
- **`0x58` con payload de 4 bytes** (`58 00 <slot> 00`): *previsualiza* la
  curva de fábrica de un preset sin activarlo (lo que hace la app mientras
  navegas la lista de presets). Respuesta: `59 00 <slot> 06 <6 bandas>`.
- **`0x58` con payload de 10 bytes** (`58 00 <slot> 06 <6 bandas>`):
  **escribe y activa** — esto es lo que se usa tanto para guardar una banda
  personalizada como (por analogía, sin verificar de forma independiente)
  para activar un preset de fábrica enviándole su propia curva conocida.

Verificado con dos capturas reales (2026-07-29): una recorriendo los 12
slots (confirma el mapeo completo abajo), otra capturando el arrastre real
de una banda a su extremo — checksums verificados a mano en ambas.

| Slot | Código | Curva de fábrica (6 bandas, 10=plano) |
|---|---|---|
| Off | `0x00` | `0a 0a 0a 0a 0a 0a` |
| Bright | `0x10` | `09 0a 0f 11 11 13` |
| Excited | `0x11` | `12 09 0b 0a 0d 0f` |
| Mellow | `0x12` | `07 09 08 07 06 04` |
| Relaxed | `0x13` | `01 07 09 07 05 02` |
| Vocal | `0x14` | `0a 10 0e 0c 0d 09` |
| Treble Boost | `0x15` | `0a 0a 0a 0c 10 14` |
| Bass Boost | `0x16` | `11 0a 0a 0a 0a 0a` |
| Speech | `0x17` | `00 0e 0d 0b 0c 00` |
| Manual | `0xa0` | (sin curva fija, editable) |
| Custom 1 | `0xa1` | (sin curva fija, editable) |
| Custom 2 | `0xa2` | (sin curva fija, editable) |

**Sin verificar de forma independiente**: que escribir la curva de un
preset de fábrica en su propio slot realmente lo "active" igual que pasa
con los slots personalizados — es una inferencia razonable por analogía,
no algo que se haya probado explícitamente byte por byte como con Custom 1.
Si al elegir un preset de fábrica desde el menú no se aplica audiblemente,
empieza por ahí.

### Herramientas para seguir explorando

```sh
# Sondear (solo lectura) con el WH-1000XM5 conectado:
APP=$(find ~/Library/Developer/Xcode/DerivedData -maxdepth 1 -iname "SonyHeadphonesMac-*")/Build/Products/Debug/SonyHeadphonesMac.app
"$APP/Contents/MacOS/SonyHeadphonesMac" --probe-sony-anc-only
"$APP/Contents/MacOS/SonyHeadphonesMac" --probe-sony-battery-only

# Cambiar el modo ANC (escritura real):
"$APP/Contents/MacOS/SonyHeadphonesMac" --set-anc-off
"$APP/Contents/MacOS/SonyHeadphonesMac" --set-anc-ambient
"$APP/Contents/MacOS/SonyHeadphonesMac" --set-anc-nc
```

Deja pasar 20-30s entre reconexiones si vas a repetir — reconectar muy
seguido parece afectar la confiabilidad de las respuestas.

## Batería

No usa el protocolo propietario de Sony — se resolvió con `IOBluetoothDevice`,
que expone un selector privado (no documentado, sin declarar en el header
público) `batteryPercentSingle` que devuelve el porcentaje real de carga.
Es el mismo mecanismo interno que macOS ya usa para mostrar la batería de
accesorios Bluetooth compatibles (por ejemplo, el desglose de
izquierda/derecha/estuche de unos AirPods en Ajustes de Sistema usa
selectores hermanos: `batteryPercentLeft`/`batteryPercentRight`/
`batteryPercentCase`). Confirmado en vivo contra el WH-1000XM5 real
(2026-07-30): devuelve el nivel correcto sin abrir ningún canal RFCOMM.
Como es API privada, el acceso se hace con cautela: se verifica
`responds(to:)` antes de invocar, y se descarta cualquier valor fuera de
`0...100` como "no disponible" en vez de asumirlo confiable a ciegas — si
Apple cambia o quita el selector en una versión futura de macOS, la app
simplemente deja de mostrar el dato en vez de fallar. Se refresca cada 60s
mientras el audífono esté conectado (la batería se agota con el tiempo, a
diferencia del ANC/EQ que no cambian solos).

### El 0% pegado

macOS contesta `0` mientras su propio handshake de batería con el audífono
está desincronizado, y eso pasa bastante más seguido que solo al conectar:
también al despertar el Mac, después de un ciclo de apagado/encendido del
audífono, y tras re-emparejar. El bug reportado ("a veces se queda en 0%")
era eso: se publicaba ese `0` como si fuera una lectura.

Ahora un `0` se trata como **"todavía no se sabe"**, no como un dato, y
solo se cree cuando se repite:

- **Durante el warm-up no se publica nada** mientras siga contestando `0`.
  Antes se publicaba en cada intento, así que la insignia decía "0%" durante
  todo el minuto de reintentos — que es exactamente el síntoma. Una insignia
  que aparece unos segundos tarde se lee mucho mejor que una que está
  segura y equivocada. Un `0` que sobrevive los 30 intentos sí se muestra:
  a esa altura una batería realmente agotada es la explicación más probable.
- **El mismo criterio aplica en régimen**, no solo al conectar — que es
  donde caen los ceros de después de despertar o de un ciclo de apagado.
  Un `0` a mitad de sesión no reemplaza un nivel bueno hasta repetirse.
- **Una lectura fallida (`nil`) ya no borra el nivel que había.** El lector
  lanza un proceso auxiliar; que un `spawn` falle una vez no dice nada
  sobre la batería, pero vaciaba la insignia hasta el sondeo siguiente, un
  minuto después.
- **Mientras no haya una lectura confiable se reintenta cada 2s**, no cada
  60s. El intervalo largo es para cuando ya hay un dato bueno.
- **Al despertar el Mac se fuerza un `refreshNow()`** (y se rehace el
  sondeo de ANC/EQ, y se suelta la sesión RFCOMM al dormir). Nada de eso
  llega como un evento de conexión, así que antes quedaba obsoleto hasta
  que algo más lo sacudiera.

## Spotify

Sección independiente del Sony: controla lo que Spotify esté haciendo, como
cualquier otro widget de barra de menú. Vía AppleScript (su diccionario es
estable, público, y no necesita la Web API ni OAuth para control básico).

Toda lectura y toda escritura es un Apple Event, demasiado caro para
dispararlo al ritmo que necesitaría una barra de progreso. La solución tiene
tres partes:

- **La posición se interpola localmente.** Una vez que se sabe dónde va la
  canción, la posición es un reloj: se adelanta cada 250ms en el proceso y
  cada sondeo la vuelve a anclar. Se mueve suave sin preguntarle a Spotify
  varias veces por segundo.
- **Los comandos se aplican de inmediato y se confirman después.** Lo que
  hacía sentir lentos a los botones no era el Apple Event (son decenas de
  ms) sino que la UI mostraba el estado viejo hasta el siguiente sondeo. Al
  tocar play/pausa el ícono cambia ya; el sondeo de confirmación (200ms
  después, porque Spotify no refleja el comando al instante) corrige si
  hiciera falta.
- **El ritmo de sondeo se adapta.** 1s con el menú abierto, 15s cerrado —
  nadie está leyendo el nombre de la canción mientras el menú no se ve, y
  la app corre todo el día. Abrir el menú fuerza un sondeo inmediato en vez
  de hacer esperar el intervalo largo.

La barra de progreso es arrastrable (`set player position to`). Mientras se
arrastra manda la posición del dedo, no la del controlador, para que el
pulgar no pelee con el tiempo corriendo por debajo; se manda un solo seek al
soltar, no uno por pixel.

Detalle de unidades, que es la parte fácil de equivocar: Spotify reporta
`duration of current track` en **milisegundos** y `player position` en
**segundos**. Ambos cruzan el puente como enteros en milisegundos a
propósito — formatear un `real` con `as string` pasa por el locale del
usuario, así que una máquina con `,` como separador decimal devolvería
"12,345" y se parsearía como basura.

## Radio

Sección independiente del Sony (no requiere el audífono conectado — solo
reproduce por la salida de audio del sistema que esté activa en ese
momento). Usa la [Radio Browser API](https://api.radio-browser.info/),
gratuita y sin necesidad de API key — solo pide identificarse vía
`User-Agent`. "Siguiente" pide una estación aleatoria nueva; "Anterior"
retrocede por el historial ya visitado sin volver a pedir nada a la red;
pedir una estación nueva después de retroceder descarta la rama "hacia
adelante" abandonada (semántica normal de historial de navegador).
Reproducción vía `AVPlayer` sobre la URL resuelta del stream (`url_resolved`,
con `url` como respaldo si viene vacía).

## Checklist de prueba manual (con el WH-1000XM5 real)

1. Emparejar el WH-1000XM5 desde Ajustes del Sistema > Bluetooth (una sola vez).
2. Abrir la app (`open` el `.app` compilado, o Run desde Xcode). Debe aparecer
   el ícono de audífonos en la barra de menú, sin ícono en el Dock.
3. Encender el WH-1000XM5 ya emparejado (o reconectar desde Ajustes) →
   debe aparecer el HUD arriba-centro de la pantalla con el nombre del
   dispositivo. El modelo 3D aparece con un pequeño rebote y da un giro
   completo de 360° en ~3s (para que se note que es 3D), y el HUD completo
   desaparece solo a los ~4s.
4. Apagar o desconectar el WH-1000XM5 → el ícono del menú debe volver al
   estado "sin conexión" (sin mostrar HUD, eso es intencional en fase 1).
5. Volver a conectar → el HUD debe volver a aparecer (verifica que el
   watcher se re-suscribe correctamente tras un ciclo completo).
6. Conectar unos AirPods u otro dispositivo Bluetooth cualquiera → **no**
   debe disparar el HUD ni cambiar el estado del menú (verifica el filtro
   de `SonyDeviceMatcher`).
7. Cerrar la app con "Salir" del menú y volver a abrirla con el WH-1000XM5
   ya conectado → el HUD/estado debe reflejar "conectado" inmediatamente
   al arrancar (cubre el camino de `pairedDevices()` ya conectados).
8. Cerrar sesión (o reiniciar) y volver a entrar → la app debe abrirse sola,
   sin Dock icon, y detectar el audífono si ya está conectado, sin que el
   usuario tenga que abrir nada. Puedes verificar el registro sin reiniciar
   con `sfltool dumpbtm | grep -A8 sonyheadphonesmac`: debe mostrar
   `Disposition: [enabled, allowed, notified]`.
9. Desde el menú, desactiva "Iniciar al iniciar sesión" y vuelve a activarlo
   → confirma con `sfltool dumpbtm` que el disposition cambia a `disabled`
   y vuelve a `enabled`.
10. Con el WH-1000XM5 conectado, abre el menú → debe aparecer un slider de
    volumen debajo de "Conectado", ya con el volumen actual del audífono
    (no en 0 ni en un valor por defecto).
11. Mueve el slider → el volumen real del WH-1000XM5 debe cambiar en el
    momento (pruébalo reproduciendo audio).
12. Cambia el volumen desde otro lado (Control Center, teclas de volumen,
    Ajustes del Sistema) mientras el menú está abierto → el slider debe
    reflejar el cambio externo sin que lo hayas tocado (confirma que el
    listener de CoreAudio está funcionando).
13. Desconecta el WH-1000XM5 con el menú abierto → el slider debe
    desaparecer (no quedar congelado en el último valor).
14. Reconéctalo → el slider debe reaparecer con el volumen correcto. Si
    tarda 1-2s en aparecer justo al reconectar, es esperado: CoreAudio
    tarda un momento en enumerar el dispositivo Bluetooth recién conectado
    (`VolumeController` reintenta la búsqueda automáticamente).
15. Con el WH-1000XM5 conectado, dispara "Sondear protocolo Sony (debug)"
    desde el menú (o `--probe-sony-protocol`) → no debe crashear la app
    pase lo que pase con el protocolo en sí. Revisa el log según la guía
    de calibración de arriba.
16. Sin el WH-1000XM5 conectado, dispara el mismo sondeo → debe loguear
    que no hay dispositivo conectado y no intentar nada más (no debe
    crashear ni quedar colgado).
17. Con el WH-1000XM5 conectado, abre el menú → debe verse el nombre del
    slot de EQ activo (no "—") a los pocos segundos de conectar (lectura
    automática).
18. Elige "Custom 1" (o el slot que esté activo) → deben aparecer 6
    sliders verticales. Mueve uno y suéltalo → debe aparecer un spinner
    junto a "Ecualizador", y al confirmar el audífono, el spinner
    desaparece y el valor queda fijo en su nueva posición.
19. Confirma auditivamente que el cambio de banda se escucha (sube el
    agudo/bajo correspondiente).
20. Elige un preset de fábrica (p. ej. "Bass Boost") desde el menú → no
    deben aparecer sliders (no es editable), y debería sonar el preset
    aplicado. **Este paso es el menos verificado — revisa la sección
    "Ecualizador" de arriba si no aplica.**
21. Toca varios botones/sliders rápido seguido (ANC y EQ mezclados) → no
    debe requerir múltiples intentos para que cada uno tome efecto (este
    fue un bug real, ver la sección de arriba sobre el fix de
    confirmación).
22. **Latencia de la sesión reutilizada**: con el menú abierto, cambia el
    modo ANC y espera a que confirme; luego cambia a otro modo. El primero
    tarda ~1s (conexión en frío), el segundo debe sentirse casi inmediato.
    En el log de debug la segunda acción debe decir "Reutilizando el canal
    ya abierto" y **no** volver a mostrar el handshake. Lo mismo mezclando
    ANC y EQ.
23. Deja el menú cerrado más de 2 minutos y vuelve a cambiar el modo →
    debe funcionar igual (reconecta en frío tras el cierre por
    inactividad), solo que otra vez con la latencia del primer cambio.
24. Apaga el audífono con la app corriendo y vuelve a encenderlo → ANC/EQ
    deben recargarse solos, y la batería debe pasar de vacía al valor real
    (nunca quedarse mostrando "0%"). Ver `--battery-test` para seguirlo con
    timestamps.
25. Duerme el Mac con el audífono conectado y despiértalo → la batería debe
    re-sincronizarse en segundos, y un cambio de ANC debe seguir
    funcionando al primer intento (la sesión RFCOMM se suelta al dormir).
26. **Spotify**: con Spotify abierto y sonando algo, abre el menú → deben
    verse canción, artista, una barra de progreso avanzando suavemente, y
    los tiempos transcurrido/total. Verifica que el total coincida con la
    duración real de la canción — si saliera 1000× más grande o más chica,
    la unidad de `duration` cambió (ver la nota de unidades en la sección
    "Spotify").
27. Toca play/pausa → el ícono debe cambiar en el momento, sin esperar. Lo
    mismo con siguiente/anterior (la barra debe volver a 0 de inmediato).
28. Arrastra la barra de progreso y suelta → Spotify debe saltar a esa
    posición, y la barra debe quedarse ahí (no volver atrás al siguiente
    sondeo).
29. Cierra Spotify con el menú abierto → la sección debe pasar a "Spotify
    no está abierto" sin barra ni controles. Vuelve a abrirlo → debe
    reaparecer sola.
30. Con Spotify sonando y el menú **cerrado**, revisa que la app no esté
    disparando Apple Events cada segundo (el ritmo pasa a 15s). Se puede
    seguir con `--spotify-test`, que fuerza el ritmo rápido a propósito.

## Créditos

El modelo 3D del WH-1000XM5 (`Resources/Sony_WH-1000XM5.usdz`) es un asset
de la comunidad, CC BY 4.0, por Zalanekee en Sketchfab — ver `CREDITS.md`
para los detalles de la licencia. El crédito también se muestra dentro de
la app, en el menú de la barra de estado.

## Notas de permisos

`Info.plist` incluye `NSBluetoothAlwaysUsageDescription` /
`NSBluetoothPeripheralUsageDescription`. La app corre sin App Sandbox por
ahora (fase 1, build de desarrollo); si más adelante se distribuye fuera
de la Mac App Store con Hardened Runtime, o se sandboxea, habrá que
revisar el entitlement `com.apple.security.device.bluetooth`.

## Siguientes fases

- **Verificar activación de presets de fábrica**: confirmar (o corregir)
  si escribir la curva propia de un preset realmente lo activa — ver nota
  en "Ecualizador".
- **Robustez del protocolo Sony**: manejar mejor el ruido de
  notificaciones no relacionadas (`0xc9,0x01` y similares) que a veces
  compiten con la respuesta que se está esperando.
- **Carátula del álbum en la sección de Spotify**: `artwork url of current
  track` está disponible, pero implica descargar y cachear la imagen, así
  que quedó fuera por ahora.
- **Batería izquierda/derecha por separado**: los selectores hermanos
  (`batteryPercentLeft`/`batteryPercentRight`) existen; falta confirmar si
  el WH-1000XM5 los contesta o si solo responde el agregado.
