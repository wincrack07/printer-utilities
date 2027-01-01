<div align="center">

<img src="docs/icon.png" width="128" alt="Ícono de Printer Utilities">

# Printer Utilities

**Herramientas de configuración y prueba para impresoras de tickets, nativas en Mac.**

G80 Utility y POS Printer Test, dos programas para Windows que vienen con estas impresoras,
reunidos en una sola app para macOS que reconoce la impresora USB apenas la conectas.

[English](README.md)

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-1d1d1f?logo=apple&logoColor=white)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/SwiftUI-3562f5)
[![Licencia: MIT](https://img.shields.io/badge/Licencia-MIT-green)](LICENSE)
[![CI](https://github.com/wincrack07/printer-utilities/actions/workflows/ci.yml/badge.svg)](https://github.com/wincrack07/printer-utilities/actions/workflows/ci.yml)

</div>

![Inicio, con las tareas de la impresora en tarjetas](docs/screenshots/app/es/home.png)

**Todavía no se ha probado con una impresora real.** Cada comando que envía la app se
comparó con los programas originales de Windows, leyéndolos y con pruebas automáticas, pero
hasta ahora ninguna impresora se ha conectado a esta app. Si la pruebas, por favor
[cuéntanos qué pasó](#cómo-contribuir).

Las impresoras de tickets como la Gainscha G80 traen programas de configuración y de prueba
que solo funcionan en Windows. Para cambiar un ajuste, cargar un logo o actualizar el
firmware desde una Mac hacía falta una PC con Windows o una máquina virtual. Printer
Utilities hace lo mismo de forma nativa: se comunica con la impresora por USB, por puerto
serie o por la red, sin Windows, sin drivers y sin programas del fabricante.

> [!NOTE]
> Printer Utilities es un proyecto independiente. No está afiliado, respaldado ni
> patrocinado por Gainscha ni por ningún otro fabricante de impresoras. Los nombres de
> productos y empresas pertenecen a sus dueños y se usan solo para indicar con qué
> impresoras y programas funciona la app.

> [!WARNING]
> Esta app no se ha probado con hardware real. Guardar ajustes en la impresora o
> actualizar su firmware puede dejarla inservible si algo sale mal. Úsala bajo tu propio
> riesgo y no actualices el firmware de una impresora que no puedas permitirte perder.

## Lo principal

- **Inicio para las tareas de todos los días.** La app abre en Inicio: la impresora y una
  tarjeta por tarea. Ve y cambia la dirección IP, busca impresoras en la red, activa o
  desactiva el zumbador, elige un juego de caracteres por idioma e imprime una muestra,
  ajusta el ancho del papel y la densidad, e imprime una página de prueba, corta o abre el
  cajón. Inicio usa los mismos comandos que las dos herramientas.
- **Las herramientas originales en Avanzado.** G80 Utility y POS Printer Test, sin
  cambios, están en Avanzado en la barra lateral. Las tres vistas comparten la misma barra
  de conexión y la misma consola de tráfico.
- **Detección USB automática.** Al conectar una impresora USB, la app la selecciona, cambia
  a USB y usa los comandos que corresponden: los de G80 Utility para una Gainscha G80 y
  los de POS Printer Test para cualquier otra. Si no puede saberlo, Inicio pregunta una
  vez. Si la desconectas, se detiene todo lo que la estaba
  usando, y si vuelves a conectar la misma impresora, se selecciona de nuevo. La detección
  solo lee los descriptores USB: nunca abre la impresora ni le envía nada.
- **Cuatro formas de conectarse.** USB, puerto serie (puerto, velocidad y control de flujo),
  red (TCP en el puerto 9100) y una búsqueda que encuentra impresoras en la red local por
  difusión UDP (IP automática).
- **G80 Utility.** Envía texto o hexadecimal, una vez o de forma periódica. Lee y guarda
  los ajustes de la impresora: red, página de códigos, velocidad y densidad de impresión,
  cortador, zumbador, interruptores DIP y más. Descarga, imprime y borra logos NV. Lee los
  contadores, el estado en vivo y los nombres de Wi-Fi y Bluetooth. Hace autopruebas y
  cortes, graba el número de serie, importa y guarda archivos de ajustes.
- **POS Printer Test.** Imprime hasta tres páginas de texto o hexadecimal, con
  repeticiones, numeración y fecha y hora, o envíalas en bucle (Envío automático). Corta el
  papel, abre el cajón, imprime la autoprueba y restablece los valores de fábrica. Cambia la
  IP, el ID y el DHCP de una impresora de red, hazle ping y vigila su estado (Monitor de
  red). La ventana Avanzado agrega páginas de códigos, códigos de barras y QR, logos NV e
  imágenes raster, interruptores DIP, marca negra, Wi-Fi, Bluetooth, tickets de turno y
  ahorro de papel. Imprimir con driver manda una página de prueba por una cola de
  impresión de macOS.
- **Confirmación antes de guardar ajustes.** Los comandos que cambian un ajuste guardado en
  la impresora piden confirmación. La pregunta dice a qué impresora va y, cuando lo hay, el
  valor que se va a escribir.
- **Actualización de firmware por HID.** El firmware de la G80 se envía al cargador de
  arranque de la impresora (USB HID). Los archivos HEX se revisan antes: si tienen sumas de
  verificación incorrectas, registros cortos o datos superpuestos, desordenados o con
  huecos, se rechazan indicando la línea.
- **Inglés y español.** La interfaz sigue el idioma del sistema o el que elijas en
  Configuración (⌘,).
- **Registro de tráfico.** Una consola hexadecimal muestra cada byte enviado y recibido,
  con su hora.
- **No envía nada por su cuenta.** La app arranca desconectada y no envía nada hasta que
  haces clic.

## Un recorrido

### Inicio

Inicio muestra la impresora seleccionada y una tarjeta por tarea: Red, Pitido, Caracteres,
Papel y corte, y Prueba. Cada tarjeta muestra solo los controles para los que la impresora
tiene un comando. En una G80, **Leer configuración** muestra los valores actuales y cada
cambio se vuelve a leer. Todo cambio de un ajuste guardado pide confirmación y nombra la
impresora y el valor. Lo que envía cada tarjeta está en [docs/home.md](docs/home.md).

### Avanzado: dos herramientas, una barra de conexión

Elige una herramienta en Avanzado, en la barra lateral, y la conexión arriba: USB, Serie
o Red. POS Printer Test tiene sus herramientas de red (Conectar, Ping, Monitor de red, IP automática)
junto al tipo de impresora.

![Ventana principal de POS Printer Test](docs/screenshots/app/es/pos-main.png)

### Contadores, estado y pruebas

La pestaña Estadísticas de G80 Utility lee los contadores de avance, líneas impresas,
cortes, aperturas del cabezal y fin de papel, el voltaje de alimentación y la temperatura
del cabezal, y lanza las pruebas que trae la impresora.

![Pestaña Estadísticas de G80 Utility](docs/screenshots/app/es/g80-4-statistics.png)

### Firmware

La pestaña Actualizar firmware espera a que el cargador de arranque de la impresora
aparezca como dispositivo USB HID, analiza el archivo y solo entonces permite instalarlo.
Mientras se instala, la app no deja salir ni cerrar la ventana.

![Pestaña Actualizar firmware de G80 Utility](docs/screenshots/app/es/g80-5-firmware.png)

### Ajustes avanzados

La ventana Avanzado de POS Printer Test reúne los comandos menos comunes: páginas de
códigos, códigos de barras, logos, interruptores DIP para impresoras de 58, 76 y 80 mm,
zumbador, densidad y sensibilidad de marca negra. Cada uno abre su propia hoja.

![Ventana Avanzado de POS Printer Test](docs/screenshots/app/es/pos-advanced.png)

### Consola hexadecimal

La consola se abre debajo de cualquiera de las dos herramientas. Registra el tráfico de
ambas y puede enviar hexadecimal directo a la impresora seleccionada.

El registro queda en memoria (las últimas 5.000 entradas) hasta que lo borras o cierras la
app; solo sale de ahí cuando copias filas. Contiene cada byte enviado a una impresora y
leído de ella, salvo:

- las escrituras POS que llevan una clave Wi-Fi, un PIN Bluetooth o un comando Wi-Fi con
  contraseña (Wi-Fi Set, Set All, Bluetooth): la fila muestra su tamaño y
  «bytes ocultos: contienen una contraseña o clave»;
- la contraseña Wi-Fi de la G80, al escribirla o leerla: ese intercambio no se registra.

Revisa lo que copias antes de compartirlo: lo demás que escribas en un comando, como una
dirección o un nombre de red, aparece tal como se envió.

![Consola hexadecimal debajo de POS Printer Test](docs/screenshots/app/es/pos-console.png)

En [docs/screenshots/app](docs/screenshots/app/) hay capturas de cada pestaña y hoja, en
inglés y en español.

## Instalación

Todavía no hay una versión para descargar: hay que compilar la app.

Requisitos:

- macOS 14 o posterior para usar la app.
- Xcode con el SDK de macOS. El paquete declara Swift tools 5.9; el desarrollo se hace con
  Xcode 27.3.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) para generar el proyecto de Xcode:
  `brew install xcodegen`.

```sh
git clone https://github.com/wincrack07/printer-utilities.git
cd printer-utilities
make apps
open "build/Printer Utilities.app"
```

`make apps` genera el proyecto de Xcode, compila la app en Release para Apple silicon e
Intel (arm64 y x86_64) con firma ad hoc y runtime reforzado, y la copia a
`build/Printer Utilities.app`. Falla si la firma no pasa `codesign --verify --strict`, si
falta alguna de las dos arquitecturas o si la app lleva el permiso de depuración
(get-task-allow). El Makefile busca XcodeGen en `/opt/homebrew/bin`; en una Mac Intel usa
`make apps XCODEGEN=$(which xcodegen)`.

### Abrirla en otra Mac

La app no está firmada con un certificado Developer ID ni notarizada, así que Gatekeeper la
bloquea en cualquier Mac distinta de la que la compiló. Para abrirla ahí puedes:

- intentar abrirla una vez y luego ir a Configuración del Sistema › Privacidad y seguridad y
  hacer clic en **Abrir de todos modos**, o
- quitarle el atributo de cuarentena antes de abrirla:

  ```sh
  xattr -dr com.apple.quarantine "Printer Utilities.app"
  ```

Para distribuirla sin estos pasos hace falta un certificado Developer ID Application y
notarizarla con Apple.

## Conexiones

| Conexión | Qué necesita |
| --- | --- |
| USB | Una impresora que aparezca como dispositivo USB de clase impresora. Si no se puede abrir porque el sistema de impresión de macOS la tiene tomada, elimina la impresora en Configuración del Sistema › Impresoras y escáneres o espera a que terminen sus trabajos, y vuelve a intentarlo. |
| Serie | Un adaptador USB a serie o un puerto que aparezca como `/dev/cu.*`. La velocidad y el control de flujo se eligen en la barra de conexión. |
| Red | La dirección IPv4 de la impresora. La impresión usa el puerto TCP 9100; Monitor de red y Nueva IP / Nuevo ID usan el puerto 4000. macOS pide permiso una vez para acceder a dispositivos de la red local. |
| IP automática | Envía una difusión UDP en la red local para encontrar impresoras y luego cambia la dirección de la que elijas. Usa el mismo permiso de red local. |
| Firmware (G80) | La impresora en modo cargador de arranque, que aparece como dispositivo USB HID con ID de fabricante 28E9 e ID de producto 028B. |
| Imprimir con driver | Una cola de impresión para la impresora en Configuración del Sistema › Impresoras y escáneres. |

La app funciona fuera del App Sandbox para poder abrir directamente los dispositivos USB y
serie. Los puertos serie y las impresoras de red nunca se seleccionan solos; solo las
impresoras USB. Dónde guarda cada herramienta sus ajustes se explica en
[docs/development.md](docs/development.md#settings) (en inglés).

## Cómo se hizo

La app reimplementa los dos programas de Windows a partir de un análisis estático de
interoperabilidad. G80 Utility (un programa .NET) se descompiló y se leyó; POS Printer Test
(un programa nativo) se desensambló y se leyó, y algunas de sus rutinas de envío se
ejecutaron en un emulador de CPU, con las llamadas a Windows simuladas, para capturar los
bytes exactos que producen. Ninguno de los dos programas se ejecutó en Windows y no se
contactó ninguna impresora. Las especificaciones resultantes están en
[docs/specs](docs/specs/README.md), y cada control de los originales está relacionado con
la app en listas de verificación: [G80 Utility](docs/g80-checklist.md) y
[POS Printer Test](docs/postest-checklist.md), con las diferencias intencionales en
[desviaciones de G80](docs/g80-deviations.md) y [desviaciones de POS](docs/postest-deviations.md)
(todo en inglés). En este repositorio no hay programas, gráficos ni código fuente
descompilado del fabricante. Los archivos de muestra que trae POS Printer Test (los dos
logos del menú Ejemplos, los tickets que imprime el botón Tradicional y dos textos de
ejemplo) son originales de este proyecto y cumplen la función de los que trae el programa de
Windows.

## Estructura del proyecto

| Ruta | Contenido |
| --- | --- |
| `Apps/PrinterUtilities` | La app: ventana, barra lateral, barra de conexión, consola, configuración, opciones de arranque; vistas de Inicio en `Home/`, de G80 Utility en `G80/` y de POS Printer Test en `POS/` |
| `Sources/PrinterKit` | Transportes (USB clase impresora, HID, serie, TCP, UDP, CUPS), codecs, ESC/POS, imágenes, registro de tráfico |
| `Sources/PrinterKitUI` | Vistas SwiftUI compartidas: conexión, consola hexadecimal, botones con confirmación |
| `Sources/G80Core` | Protocolo G80, parámetros, actualizador de firmware |
| `Sources/POSTestCore` | Comandos POS, cola de envío, Printer.ini, herramientas de red |
| `Sources/UtilitiesCore` | La compuerta de conexión que comparten ambas herramientas, detección USB, sugerencia de herramienta |
| `Sources/PrinterUtilitiesModel` | Los modelos de la app, separados de las vistas para que las pruebas los usen; los de Inicio en `Home/` |
| `Tests/` | Un target de pruebas por biblioteca |
| `docs/` | Arquitectura, especificaciones, listas de verificación, capturas; fuentes del ícono y del logo en `brand/` |
| `Scripts/make-samples.swift` | Dibuja los logos de ejemplo y escribe los tickets de ejemplo |

[docs/architecture.md](docs/architecture.md) explica cómo las dos herramientas comparten una
impresora y [docs/PrinterKit.md](docs/PrinterKit.md) muestra cómo usar la biblioteca de
transportes por separado. Los comandos de compilación, los archivos de ajustes y las
opciones de arranque están en [docs/development.md](docs/development.md) (en inglés).

## Pruebas

```sh
swift test      # o: make test
```

Las pruebas usan solo archivos de ejemplo, transportes simulados y conexiones de red por
loopback. Nunca abren un dispositivo conectado ni envían trabajos de impresión. Las
pruebas están en cinco targets (PrinterKitTests, G80CoreTests, POSTestCoreTests,
UtilitiesCoreTests y PrinterUtilitiesModelTests); `swift test` muestra el total actual. La [CI](.github/workflows/ci.yml)
las corre en macOS con cada push y pull request a `main`.

## Cómo contribuir

Lo que más ayuda ahora es un reporte con una impresora real. Abre un
[issue](https://github.com/wincrack07/printer-utilities/issues) con:

- marca, modelo y versión de firmware de la impresora (de la página de autoprueba, si la
  imprime);
- la conexión (USB, adaptador serie, red), tu Mac y tu versión de macOS;
- el commit que compilaste;
- qué hiciste, qué esperabas y qué hizo la impresora;
- el tráfico de la consola hexadecimal para esa acción (selecciona las filas y cópialas);
- si cambiaste ajustes, los valores leídos antes y después.

Empieza por acciones que solo leen (ajustes, contadores y estado) y por imprimir antes de
guardar ajustes, y no actualices el firmware si no puedes recuperar la impresora.
[docs/first-hardware-test.es.md](docs/first-hardware-test.es.md) indica los pasos en orden,
del más seguro al más arriesgado, y qué anotar en cada uno.

También son bienvenidas las correcciones y los pull requests. Corre `swift test` antes de
abrir uno; lee [docs/architecture.md](docs/architecture.md) antes de cambiar cómo funcionan
las conexiones y [AGENTS.md](AGENTS.md) para las convenciones del proyecto.

## Licencia

[MIT](LICENSE) © 2026 Julio Saldaña
