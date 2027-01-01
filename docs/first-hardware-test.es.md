# Primera prueba con impresoras reales

Hasta ahora la app se ha probado con simulaciones, no con impresoras. Este es el orden para
probarla con hardware, del paso más seguro al más arriesgado. Termina cada paso antes del
siguiente y detente ante la primera sorpresa: copia las filas de la consola hexadecimal y
[abre un issue](https://github.com/wincrack07/printer-utilities/issues).

Ten un archivo de texto abierto y anota, en cada paso, lo que pide la lista, además del
commit que compilaste, tu Mac, tu versión de macOS y la hora.

## 1. Nada conectado

Desconecta todas las impresoras y abre la app. Déjala en Inicio un minuto y luego abre G80
Utility, POS Printer Test, la consola hexadecimal, Avanzado y Net Monitor sin pulsar nada que
envíe. Cierra la ventana y vuelve a abrirla desde el Dock, dos veces.

Lo esperado: la consola sigue vacía; la barra no muestra ninguna impresora.

Anota: cualquier cosa que aparezca en la consola o en la línea de estado.

## 2. Una impresora USB, solo detección

Conecta una impresora. No pulses nada todavía.

Lo esperado: aparece en la barra y queda seleccionada; la consola sigue vacía.

Anota: el nombre, el fabricante y el número de serie que muestra la barra; la herramienta
que sugiere la app; los ID de fabricante y de producto USB (Información del sistema › USB).
Desconéctala, espera, vuelve a conectarla y anota si queda seleccionada otra vez.

## 3. Comandos de solo lectura en una G80

Imprime la página de autoprueba de la propia impresora (normalmente: mantén FEED pulsado al
encenderla). Luego, en G80 Utility, lee los ajustes, los contadores y el estado. Nada de esto
cambia la impresora.

Lo esperado: los valores leídos coinciden con la página de autoprueba.

Anota: cada valor de la página junto al valor leído, y cualquier campo que difiera o quede
vacío.

## 4. Una línea de texto corta

En el área de contenido de POS Printer Test, deja exactamente esto: pestaña de contenido 1,
**HEX** desactivado, **Repetir** (Rep) en 1, **N.º** (No.) desactivado y **Fecha y hora**
(Timestamp) desactivado. Escribe `TEST`, pulsa Retorno para que el texto termine en un salto
de línea y haz clic en **Imprimir** (Print). Luego conecta la consola hexadecimal y envía
`54 45 53 54 0A` («TEST» y un salto de línea).

Lo esperado: cada uno imprime una línea. La consola muestra `54 45 53 54 0D 0A` para
Imprimir (el área de texto termina las líneas con CR LF) y `54 45 53 54 0A` para la consola.

Anota: si cada uno se imprimió una vez y solo una. Luego espera 10 segundos sin hacer nada (la app
cierra un puerto USB inactivo a los 5 segundos) y anota si la impresora reacciona. Cambia a
la otra herramienta y vuelve, y comprueba que no se imprime nada.

## 5. Detener cosas

- En G80 Utility, inicia el monitor de estado y detenlo. Inicia un envío periódico con un
  texto corto, deja que imprima dos veces y detenlo.
- Conecta la consola hexadecimal, envía una línea y desconéctala.
- Con el monitor en marcha, desconecta la impresora y vuelve a conectarla.
- Con el monitor en marcha, cierra la ventana y vuelve a abrirla.

Lo esperado: después de cada parada, desconexión o cierre no se imprime nada más y la consola
no muestra escrituras nuevas. La línea de estado dice cuántos envíos periódicos se
completaron.

Anota: cualquier cosa impresa o registrada después de una parada.

Luego conecta una segunda impresora. Selecciona la primera y vuelve a leer sus ajustes.

Lo esperado: los valores son los de la primera impresora, no los de la segunda.

Anota: qué impresora selecciona la barra cuando llega la segunda.

Desconecta la segunda impresora. Antes de nada más, comprueba que la barra nombra la
impresora que quieres (su número de serie, o su ubicación USB si no tiene) y vuelve a
seleccionarla si no.

## 6. Red y serie

Usa una red aislada (un switch o router con solo la Mac y la impresora) y ajustes que no te
importe perder. Conéctate por red y luego por serie si la impresora tiene puerto, y repite
los pasos 3 y 4 en cada una. Prueba Ping, la prueba de conexión y Search de Auto Set IP;
Search no cambia nada.

Lo esperado: los mismos resultados que por USB.

Anota: la dirección, la máscara y la puerta de enlace de la impresora antes de empezar, y
cualquier paso que se comporte distinto que por USB.

Por serie, las velocidades empiezan en 1200 baudios. Por debajo de 9600 todo tarda más: a
1200 baudios un logo G80 de tamaño completo (640 × 2304) tarda unos 26 minutos, y la app
rechaza una escritura G80 que no podría terminar en 30 minutos a la velocidad del puerto
(“Demasiado grande para enviarlo en una transferencia”). Usa 9600 baudios o más para los
logos.

## 7. Un ajuste guardado que puedas deshacer

Usa la densidad de impresión. En Parámetros (Parameter Setting) de G80 Utility, léela y
anota su valor. Cámbiala solo con el botón **Aplicar** (Set) de la fila de densidad, vuelve a
leerla, ponle otra vez el valor que anotaste y léela de nuevo. No uses **Grabar selección**
(Write selected) para esto: escribe todos los campos marcados, puede generar una dirección
MAC nueva y escribe los interruptores DIP por software con la velocidad en baudios, así que
no es para una primera prueba. En una impresora POS, usa **Aplicar** en Densidad de
impresión de Inicio; no se puede leer de vuelta, así que compruébalo en la siguiente
impresión.

Lo esperado: cada lectura muestra el valor que pusiste.

Anota: los tres valores leídos.

Luego, de uno en uno: corta el papel; abre el cajón de dinero. Anota el resultado de cada
uno.

Los logos van al final, y solo si los logos guardados en la impresora no te importan o los
tienes guardados en otro sitio: descargar reemplaza todos los logos guardados. Conecta la
impresora por una sola interfaz (desconecta el cable de red mientras pruebas por USB, y al
revés) y detén antes el monitor de estado, el envío temporizado, AutoSend y Net Monitor.
Descarga un logo, imprímelo, bórralo y anota cada resultado. No apagues la impresora ni
cierres la app mientras se envía un logo.

Si aun así se corta la transferencia de un logo (cable desconectado, impresora apagada),
apaga y enciende la impresora antes de nada, muestre lo que muestre la barra. La app dice
cuántos bytes llegaron, o que no puede saberlo, y la barra muestra **Apaga y enciende**
*impresora* con **Reiniciada** (varias impresoras se agrupan en una lista, cada una con su
**Reiniciada**). Hasta que pulses **Reiniciada**, la app no envía nada a ninguna impresora,
desde ninguna herramienta, y los monitores se detienen: no puede saber si una impresora USB y
una dirección de red son la misma máquina. Esto se mantiene aunque cierres la app y la
vuelvas a abrir. Pulsa **Reiniciada** solo después de apagarla y encenderla, y vuelve a
iniciar lo que estuviera en cola o repitiéndose (AutoSend, un envío temporizado, el monitor):
nada de eso se reanuda solo. Anota si la impresora imprimió basura o guardó un logo roto
antes del reinicio.

## 8. Ajustes que pueden dejarte sin conexión

Antes de este paso, ten todo esto listo:

- El procedimiento de reinicio con botones de tu modelo exacto, del manual o del fabricante.
  **Valores de fábrica** (Factory default) de G80 Utility no restaura los valores de
  fábrica: borra los contadores, escribe los ajustes que hay en el formulario e imprime la
  autoprueba larga ([SPEC.md](specs/g80/SPEC.md#maintenance-and-factory), línea 253).
- Anotado a partir de una lectura o de la página de autoprueba: DHCP activado o no,
  dirección MAC, modo USB, velocidad en baudios y el estado de los interruptores DIP (por
  software o por hardware, y cada interruptor).
- Otra forma de llegar a la impresora que ya hayas probado (USB y red, o serie).
- Una dirección IP sin usar en la red aislada, reservada para la impresora.

Cambia la dirección IP, el modo USB o la velocidad en baudios de uno en uno. Anota antes el
valor anterior y cómo lo vas a restaurar. Tras una dirección nueva, Inicio la sigue solo
cuando la impresora responde en ella; si dice que sigue usando la anterior, apaga y enciende
la impresora y usa Buscar.

En una G80, esa comprobación escribe en la dirección nueva: la sonda `1F 1B 10 04 00` y la
lectura de la IP `1F 1B 1F 53 5A 4A 42 5A 46 30 10 01`, hasta tres veces, con un segundo entre
cada una. Cuenta con verlas en una captura. La comprobación no distingue la impresora de un
segundo dispositivo que haya tomado la misma IP entre las dos conexiones, así que deja la
dirección nueva sin usar en la red de prueba.

No pruebes las credenciales Wi-Fi en la primera sesión.

Firmware: solo en una impresora de repuesto, con un firmware verificado para ese modelo exacto
y una fuente de alimentación que no se vaya a desconectar. Antes de actualizar nada, pon la
impresora en modo bootloader, abre la pestaña de firmware de G80 Utility y anota el
dispositivo que muestra, con los ID de fabricante y de producto de Información del sistema ›
USB, sin abrir un archivo ni actualizar. Si no es la que esperas, detente ahí.

## Lo que solo una impresora real puede responder

Las simulaciones no pueden decirnos esto. Informa de cada punto que puedas observar, con el
modelo y la versión de firmware:

- Si las respuestas de la G80 a la sonda y a las lecturas coinciden con lo que esperan los
  analizadores, y cada campo se lee sin «No se entendieron algunos valores».
- Si los niveles de densidad corresponden a lo que se imprime, y si cada interruptor DIP por
  software actúa como dice su etiqueta (la polaridad de Cortador, Zumbador y Prohibir chino).
- Si se interrumpe la definición de un logo (desconectando a mitad de la transferencia), si
  la impresora se recupera sola o hay que apagarla y encenderla.
- Si una impresora POS conserva una definición de logos de varias imágenes enviada por
  conexiones TCP separadas.
- Si una G80 responde en una dirección IP nueva de inmediato o solo después de reiniciarse.
- Si el puerto USB se comporta bien después de que la app lo cierra por inactividad, si
  funciona el control de flujo serie, y los resultados del cortador, el cajón y, solo en una
  impresora de repuesto, la recuperación del bootloader.
