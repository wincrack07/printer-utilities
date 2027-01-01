<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/banner-dark-es.png">
    <img alt="Printer Utilities para macOS se conecta a impresoras de tickets por USB, por puerto serie o por red." src="assets/banner-light-es.png" width="100%">
  </picture>
</p>

<p align="center">
  <img alt="macOS 14 o posterior" src="https://img.shields.io/badge/macOS-14%2B-f1b82d?style=flat-square&labelColor=2b1b0f">
  <img alt="Swift 5.9" src="https://img.shields.io/badge/Swift-5.9-dce7f5?style=flat-square&labelColor=2b1b0f">
  <img alt="Universal para Apple silicon e Intel" src="https://img.shields.io/badge/universal-arm64%20%2B%20x86__64-fdfcfa?style=flat-square&labelColor=2b1b0f">
  <img alt="Inglés y español" src="https://img.shields.io/badge/idiomas-EN%20%C2%B7%20ES-dce7f5?style=flat-square&labelColor=2b1b0f">
  <a href="LICENSE"><img alt="Licencia MIT" src="https://img.shields.io/badge/licencia-MIT-f1b82d?style=flat-square&labelColor=2b1b0f"></a>
</p>

<p align="center">
  <a href="README.md">English</a> · <b>Español</b>
</p>

<p align="center">
  <b>Configura y prueba impresoras de tickets con G80 Utility y POS Printer Test en una sola app nativa para Mac.</b>
</p>

```bash
git clone https://github.com/wincrack07/printer-utilities.git
cd printer-utilities
make apps
open "build/Printer Utilities.app"
```

Compila la app con Xcode y [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). Todavía no hay una versión compilada para descargar.

**La app pasa las [pruebas automatizadas](https://github.com/wincrack07/printer-utilities/actions/workflows/ci.yml). Nadie la ha probado todavía con una impresora real.** Empieza por la [guía para la primera prueba](docs/first-hardware-test.es.md). Guardar ajustes o actualizar el firmware puede dejar la impresora inservible. Cargar logos NV en la impresora puede reemplazar todos los que tenga guardados.

---

## ✦ Qué hace

Las impresoras de tickets como la Gainscha G80 traen herramientas que solo funcionan en Windows. Printer Utilities recrea G80 Utility y POS Printer Test en Swift y SwiftUI. Puedes comunicarte directamente con la impresora desde una Mac sin necesidad de una PC con Windows, una máquina virtual, un driver ni los programas del fabricante.

|   |   |
|---|---|
| **Inicio** | La app se abre aquí, sin conexión. No envía nada hasta que haces clic. Cada tarjeta usa los mismos comandos que las herramientas completas y muestra solo los controles disponibles para la impresora seleccionada. |
| **Red** | Busca impresoras en la red local, comprueba la conexión y cambia la dirección IP. En una G80 puedes leer la dirección actual y en una POS puedes configurar el DHCP. |
| **Pitido** | Activa o desactiva el zumbador y el pitido al cortar el papel. |
| **Caracteres** | Elige un juego de caracteres por idioma e imprime una muestra. |
| **Papel y corte** | Ajusta el ancho del papel, la densidad de impresión y el corte automático. |
| **Prueba** | Imprime una página de prueba, corta el papel o abre el cajón. |
| **Avanzado** | Abre cualquiera de las dos herramientas completas en la barra lateral. Ambas comparten la barra de conexión y la consola hexadecimal con Inicio. |
| **Idioma** | Usa el idioma del sistema o elige inglés o español en Configuración (⌘,) y reinicia la app. |

En una G80, **Leer configuración** llena las tarjetas con los valores actuales. Inicio vuelve a leer cada valor después de cambiarlo. Una impresora POS no permite consultar esos ajustes, así que Inicio muestra el valor enviado. La [lista de comandos de Inicio](docs/home.md) detalla qué envía cada tarjeta.

## ✦ Un vistazo

<table>
<tr>
<td width="50%"><b>Inicio</b><br><img src="docs/screenshots/app/es/home.png" alt="La impresora seleccionada y cinco tarjetas para las tareas de todos los días"></td>
<td width="50%"><b>POS Printer Test</b><br><img src="docs/screenshots/app/es/pos-main.png" alt="Páginas de texto y hexadecimal con las herramientas de red junto al tipo de impresora"></td>
</tr>
<tr>
<td width="50%"><b>G80 Utility · Estadísticas</b><br><img src="docs/screenshots/app/es/g80-4-statistics.png" alt="Contadores, voltaje de alimentación, temperatura del cabezal y pruebas de la impresora"></td>
<td width="50%"><b>G80 Utility · Actualizar firmware</b><br><img src="docs/screenshots/app/es/g80-5-firmware.png" alt="Cargador de arranque USB y selección del archivo de firmware"></td>
</tr>
<tr>
<td width="50%"><b>POS Printer Test · Avanzado</b><br><img src="docs/screenshots/app/es/pos-advanced.png" alt="Controles para códigos de barras, logos, interruptores DIP y ajustes de papel"></td>
<td width="50%"><b>Consola hexadecimal</b><br><img src="docs/screenshots/app/es/pos-console.png" alt="Registro de tráfico compartido y campo para enviar hexadecimal debajo de POS Printer Test"></td>
</tr>
</table>

**G80 Utility** envía texto o hexadecimal una vez o a intervalos. Lee y cambia los ajustes de red, la página de códigos, la velocidad, la densidad, el cortador, el zumbador y los interruptores DIP. Puedes importar o guardar archivos de ajustes, grabar el número de serie, consultar los nombres de Wi-Fi y Bluetooth, y cargar, imprimir o borrar logos NV.

Consulta el estado en tiempo real o abre **Estadísticas** para ver el voltaje de alimentación, la temperatura del cabezal y los contadores de avance de papel, líneas impresas y cortes. También puedes ver cuántas veces se abrió el cabezal o se acabó el papel. También puedes hacer una autoprueba o indicar cuántos cortes quieres en **Corte continuo**.

**POS Printer Test** imprime hasta tres páginas de texto o hexadecimal. Puedes repetirlas, numerarlas, agregar fecha y hora o enviarlas en bucle con **Envío automático**. Corta el papel, abre el cajón, imprime la autoprueba o restablece los valores de fábrica. Junto al tipo de impresora están **Conectar**, **Ping**, **Monitor de red** e **IP automática**. Puedes revisar el estado de la impresora con **Monitor de red** o cambiar la dirección IP, el ID y la configuración de DHCP.

La ventana **Avanzado** abre una hoja por tarea. Incluye páginas de códigos, códigos de barras y QR, logos NV, imágenes raster, interruptores DIP para impresoras de 58, 76 y 80 mm, zumbador, densidad, sensibilidad de marca negra, Wi-Fi, Bluetooth, tiques de turno y ahorro de papel.

[Ver todas las pestañas y hojas en inglés y español](https://github.com/wincrack07/printer-utilities/tree/main/docs/screenshots/app).

## ✦ Conexiones

Elige **USB**, **Serie** o **Red** en la barra superior. La app funciona fuera del App Sandbox para acceder directamente a los dispositivos USB y serie. Solo las impresoras USB se seleccionan automáticamente.

|   |   |
|---|---|
| **USB** | Conecta un dispositivo USB de clase impresora. Si macOS lo está usando, espera a que terminen los trabajos de impresión o elimina la impresora en Configuración del Sistema › Impresoras y escáneres y vuelve a intentarlo. |
| **Serie** | Elige un puerto integrado o un adaptador USB a serie que aparezca como `/dev/cu.*`. Ajusta la velocidad en baudios y el control de flujo en la barra. |
| **Red** | Ingresa la dirección IPv4 de la impresora. La impresión usa TCP directo en el puerto 9100. POS Printer Test usa el puerto 4000 para Monitor de red, Aplicar nueva IP y Nuevo ID. |
| **IP automática** | Busca impresoras por difusión UDP y cambia la dirección de la que elijas. La búsqueda y la conexión directa por red usan el mismo permiso de red local que macOS solicita una sola vez. |
| **Imprimir con driver** | Envía una página de prueba por una cola de impresión de macOS configurada en Impresoras y escáneres. |
| **Firmware de la G80** | El cargador de arranque de la impresora aparece como dispositivo USB HID con ID de fabricante `28E9` e ID de producto `028B`. |

**La detección USB** lee los descriptores sin abrir la impresora ni enviarle un solo byte. Si no hay una operación en curso, la app cambia a USB y selecciona la impresora que acabas de conectar. Inicio usa los comandos de G80 Utility para una Gainscha G80 y los de POS Printer Test para las demás impresoras de tickets. Si no puede identificarla, te pregunta y recuerda tu elección. Al desconectarla, se detienen las operaciones que la usaban. Si vuelves a conectar la misma impresora, la app la selecciona de nuevo.

## ✦ Ajustes guardados, logos y firmware

**Revisa el nombre de la impresora antes de confirmar.** La app pide confirmación al cambiar un ajuste guardado. Te muestra la impresora y, cuando corresponde, el valor nuevo. Úsala bajo tu propio riesgo.

- **Logos NV.** Asegúrate de tener una copia de los logos actuales. **Cargar logos** puede reemplazarlos todos. Usa una sola conexión y deja la impresora encendida hasta que termine la transferencia.
- **Firmware de la G80.** Actualiza el firmware solo en una impresora de repuesto que puedas recuperar. Usa el firmware de ese modelo exacto. **Actualizar firmware** espera a que aparezca el cargador de arranque y revisa el archivo HEX. Si hay sumas de verificación incorrectas, registros cortos o datos superpuestos, con huecos o fuera de orden, la app rechaza el archivo e indica la línea. Durante la actualización no puedes cerrar la ventana ni salir de la app.
- **Transferencias interrumpidas.** Si se interrumpe el envío de una trama de logo o de firmware, la app [pone la impresora en cuarentena](docs/architecture.md#quarantine). Bloquea los envíos a **todas las impresoras**, incluso si cierras y vuelves a abrir la app. Apaga y enciende la impresora afectada y después haz clic en **Reiniciada** en la barra. Los trabajos en cola o periódicos no se reanudan solos.

## ✦ Consola hexadecimal

Abre la consola debajo de cualquiera de las dos herramientas para enviar hexadecimal directo a la impresora seleccionada. Registra los bytes que ambas herramientas envían y reciben, con su hora. Las últimas 5.000 entradas quedan en memoria hasta que borras el registro o cierras la app. Solo se exportan las filas que copias.

- POS Printer Test muestra la cantidad de bytes y oculta los datos cuando un envío contiene una clave o contraseña de Wi-Fi o un PIN de Bluetooth. Esto incluye **Aplicar Wi-Fi**, **Aplicar todo** y **Bluetooth**.
- G80 Utility omite todo el intercambio al leer o guardar la contraseña de Wi-Fi.

Revisa las filas antes de compartirlas. Las direcciones, los nombres de red y otros datos que escribas en los comandos pueden aparecer tal como los enviaste.

## ✦ Compilación y pruebas

La app requiere macOS 14 o posterior. Usa Xcode con el SDK de macOS y XcodeGen. El desarrollo se hace con Xcode 27.3. [Package.swift](Package.swift) declara Swift tools 5.9.

```bash
swift test
make apps
```

**`swift test`** (o `make test`) usa datos de prueba, transportes simulados y conexiones de red por loopback. Nunca abre dispositivos conectados ni envía trabajos de impresión. El resultado muestra el total de pruebas de `PrinterKitTests`, `G80CoreTests`, `POSTestCoreTests`, `UtilitiesCoreTests` y `PrinterUtilitiesModelTests`. La [CI](.github/workflows/ci.yml) las ejecuta en macOS con cada push y pull request a `main`.

**`make apps`** genera el proyecto de Xcode y copia la compilación Release a `build/Printer Utilities.app`. Usa firma ad hoc y runtime reforzado. La compilación falla si no pasa `codesign --verify --strict`, si falta alguna de las dos arquitecturas (arm64 o x86_64) o si está presente el permiso de depuración (`get-task-allow`).

El [Makefile](Makefile) busca XcodeGen en `/opt/homebrew/bin`. En una Mac Intel usa `make apps XCODEGEN=$(which xcodegen)`.

<details>
<summary><b>Abrir la app en otra Mac</b></summary>

La app no tiene firma de Developer ID Application ni está notarizada por Apple. Gatekeeper puede bloquearla al copiarla a otra Mac. Abre solo una copia de confianza que hayas verificado.

- En macOS 14, haz clic derecho en la app en el Finder, elige **Abrir** y confirma.
- [A partir de macOS 15](https://developer.apple.com/news/?id=saqachfa), intenta abrirla una vez y luego ve a Configuración del Sistema › Privacidad y seguridad y elige [Abrir de todos modos](https://support.apple.com/es-lamr/102445).

Si compilaste y verificaste la app, también puedes quitarle el atributo de cuarentena. Ejecuta este comando en la carpeta que contiene la app.

```bash
xattr -dr com.apple.quarantine "Printer Utilities.app"
```

Para distribuirla sin estos pasos se necesita un certificado Developer ID Application y la notarización de Apple.

</details>

## ✦ Cómo se hizo

Las [especificaciones de interoperabilidad](docs/specs/README.md) se basan en la lectura del código .NET descompilado de G80 Utility y del código desensamblado de POS Printer Test, un programa nativo. Para capturar los bytes exactos se ejecutaron algunas rutinas de envío de POS en un emulador de CPU con llamadas a Windows simuladas. Durante el análisis no se ejecutó ninguno de los dos programas en Windows ni se conectó una impresora. Cada comando se comparó con los originales mediante revisión del código y pruebas automatizadas.

| Herramienta | Controles originales | Diferencias intencionales |
|---|---|---|
| G80 Utility | [Lista de verificación](docs/g80-checklist.md) | [Diferencias de G80](docs/g80-deviations.md) |
| POS Printer Test | [Lista de verificación](docs/postest-checklist.md) | [Diferencias de POS](docs/postest-deviations.md) |

**Printer Utilities es un proyecto independiente.** No está afiliado a Gainscha ni a ningún otro fabricante de impresoras, ni cuenta con su respaldo o patrocinio. Los nombres de empresas y productos pertenecen a sus dueños y se usan para identificar las impresoras y herramientas.

El repositorio no incluye binarios, firmware, gráficos, archivos de muestra ni código fuente descompilado del fabricante. Los dos logos del menú **Ejemplos**, los tickets que imprime **Tradicional** y los dos textos de muestra se crearon para este proyecto.

[Licencia MIT](LICENSE) © 2026 Julio Saldaña.

## ✦ Cómo contribuir

Lo que más ayuda ahora es un reporte de una prueba con una impresora real. Sigue en orden la [guía para la primera prueba](docs/first-hardware-test.es.md). Lee los ajustes, los contadores y el estado, y haz una prueba de impresión de una línea antes de guardar cambios. Si algo te sorprende, detente y [abre un issue](https://github.com/wincrack07/printer-utilities/issues) con estos datos.

- Marca, modelo y versión del firmware de la impresora según la página de autoprueba, si está disponible.
- Conexión o adaptador, modelo de Mac, versión de macOS y commit que compilaste.
- Qué hiciste, qué esperabas y qué hizo la impresora.
- Las filas correspondientes de la consola hexadecimal, sin datos privados.
- Los valores leídos antes y después de cambiar cualquier ajuste.

También son bienvenidas las correcciones y los pull requests. Ejecuta `swift test` antes de abrir un pull request. Consulta las convenciones en [AGENTS.md](AGENTS.md) y lee la [guía de arquitectura](docs/architecture.md) antes de cambiar cómo comparten la impresora las dos herramientas.

La [guía de desarrollo](docs/development.md) explica cómo compilar, dónde están los [archivos de ajustes](docs/development.md#settings) y qué opciones de arranque hay. [PrinterKit](docs/PrinterKit.md) muestra cómo usar la biblioteca de transportes por separado. Estas guías están en inglés.

<details>
<summary><b>Archivos</b></summary>

```text
Apps/PrinterUtilities/          ventana, barra lateral, barra de conexión, consola, configuración y opciones de arranque
├── Home/                       tareas de todos los días
├── G80/                        vistas de G80 Utility
└── POS/                        vistas de POS Printer Test
Sources/
├── PrinterKit/                 USB de clase impresora, HID, serie, TCP, UDP, CUPS, códecs, ESC/POS, imágenes y registro de tráfico
├── PrinterKitUI/               vistas SwiftUI compartidas para la conexión, la consola hexadecimal y los botones con confirmación
├── G80Core/                    protocolo G80, parámetros y actualización de firmware
├── POSTestCore/                comandos POS, cola de envío, Printer.ini y herramientas de red
├── UtilitiesCore/              control de conexión compartido, detección USB y sugerencias de herramienta
└── PrinterUtilitiesModel/      modelos que se prueban por separado de las vistas, con los de las tarjetas en Home/
Tests/                          cinco targets de pruebas para las bibliotecas
Scripts/make-samples.swift      dibuja los logos de muestra y genera los tickets
docs/                           arquitectura, especificaciones, listas de verificación y capturas
└── brand/                      fuentes del ícono y del logo
assets/                         banners del README, su código fuente, el script para generarlos y el logo del pie de página
```

</details>

---

<p align="center">
  <a href="https://juliosaldana.com"><img src="assets/made-by.png" width="56" alt="Logo de Julio Saldaña"></a><br>
  <sub>Hecho por <a href="https://juliosaldana.com"><b>Julio Saldaña</b></a> · <a href="LICENSE">MIT</a></sub>
</p>
