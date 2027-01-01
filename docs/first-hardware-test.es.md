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

Escribe una línea de texto corta en POS Printer Test y envíala.

Lo esperado: se imprime una línea; la consola muestra los bytes enviados.

Anota: si se imprimió una vez y solo una. Luego espera 10 segundos sin hacer nada (la app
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

## 6. Red y serie

Usa una red aislada (un switch o router con solo la Mac y la impresora) y ajustes que no te
importe perder. Conéctate por red y luego por serie si la impresora tiene puerto, y repite
los pasos 3 y 4 en cada una. Prueba Ping, la prueba de conexión y Search de Auto Set IP;
Search no cambia nada.

Lo esperado: los mismos resultados que por USB.

Anota: la dirección, la máscara y la puerta de enlace de la impresora antes de empezar, y
cualquier paso que se comporte distinto que por USB.

## 7. Un ajuste guardado que puedas deshacer

Elige un ajuste que puedas volver a poner, como la densidad de impresión. Léelo y anota su
valor. Cámbialo, vuelve a leerlo, ponle otra vez el valor que anotaste y léelo de nuevo.

Lo esperado: cada lectura muestra el valor que pusiste.

Anota: los tres valores leídos.

Luego, de uno en uno: descarga un logo e imprímelo, y bórralo; corta el papel; abre el cajón
de dinero. Anota el resultado de cada uno.

## 8. Ajustes que pueden dejarte sin conexión

Cambia la dirección IP, el modo USB o la velocidad en baudios solo si sabes cómo volver: el
procedimiento de reinicio de la impresora, otra conexión que siga funcionando o el manual.
Anota antes el valor anterior y cómo lo vas a restaurar.

Firmware: solo en una impresora de repuesto, con un firmware verificado para ese modelo exacto
y una fuente de alimentación que no se vaya a desconectar. Antes de actualizar nada, pon la
impresora en modo bootloader, abre la pestaña de firmware de G80 Utility y anota el
dispositivo que muestra, con los ID de fabricante y de producto de Información del sistema ›
USB, sin abrir un archivo ni actualizar. Si no es la que esperas, detente ahí.
