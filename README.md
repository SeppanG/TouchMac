# TouchMac

<img src="Resources/TouchMac.iconset/icon_256x256.png" width="128" align="right" alt="Icona TouchMac">

Driver touch per macOS, in spazio utente, per i monitor touch USB (HID multi-touch "da Windows")
che macOS non supporta da solo. Rende l'uso del monitor touch simile a Windows: tocco, multi-touch,
gesti, tasto destro e tastiera a schermo automatica.

Il codice è originale e usa solo API pubbliche Apple (IOKit HID, CGEvent, Accessibilità). Per il pinch
nativo usa anche due campi CGEvent non documentati. Non serve nessuna estensione del kernel né di sistema.

## Funzioni

| Gesto | Azione |
|---|---|
| Tocco | Clic |
| Due tocchi rapidi | Doppio clic (anche triplo) |
| Tocco lungo | Clic destro |
| Tocco con due dita | Clic destro |
| Un dito che si muove | Trascina come il mouse, oppure scorre (impostabile) |
| Due dita in su/giù/lato | Scorrimento con inerzia |
| Pinch con due dita | Zoom (gesto nativo come il trackpad, oppure ⌘+ / ⌘−) |
| Tre dita a sinistra/destra | Cambia scrivania |
| Tre dita su / giù | Mission Control / Exposé dell'app |

Altre funzioni:
- **Tastiera a schermo automatica**: si apre quando tocchi un campo di testo e non toglie il focus all'app.
- **Calibrazione** a 5 punti ("centramento").
- **Regolazioni** dal menu: sensibilità del tocco, velocità di scorrimento e di zoom, durata del tocco lungo, velocità del doppio tocco, ripristino delle impostazioni predefinite.
- Scelta dello schermo touch, avvio al login, log di diagnostica (`~/Library/Logs/TouchMac.log`).

### Modalità DJ (MIDI multi-touch)

macOS ha un solo puntatore, quindi i clic simulati non permettono di tenere premuti due controlli insieme.
La modalità DJ risolve il problema: disegni delle **zone** sopra i controlli dell'app (per esempio VirtualDJ)
e ogni dito che tocca una zona invia **MIDI**, indipendentemente dalle altre dita. TouchMac crea un
controller MIDI virtuale chiamato **"TouchMac DJ"**.

- **Pulsante / pad**: Note On quando tocchi, Note Off quando sollevi il dito.
- **Fader verticale / orizzontale**: CC con valore 0-127 in base alla posizione del dito.
- **Manopola**: CC; trascina su o giù per cambiare il valore.
- Le dita che toccano fuori dalle zone continuano a fare da mouse.

Come si usa con VirtualDJ:
1. Menu di TouchMac › Modalità DJ › **Modifica zone DJ…**. Trascina sullo schermo per disegnare una zona
   sopra ogni controllo e scegli il tipo. Fai clic su una zona per rinominarla, cambiarne il tipo o eliminarla.
   Esc per finire.
2. Attiva **Modalità DJ attiva**.
3. In VirtualDJ: Impostazioni › Controllers › "TouchMac DJ". Per ogni zona usa **Learn**: tocca la zona
   (o "Invia MIDI di prova" dal suo menu) e assegna l'azione, per esempio `deck 1 play_pause` o `deck 1 volume`.

#### Modificare le zone e salvare più disposizioni

In **Modifica zone DJ**: trascina sul vuoto per disegnare una zona, trascina una zona per **spostarla**,
trascina il suo angolo in basso a destra per **ridimensionarla**, tocca una zona per il suo menu
(controllo VirtualDJ, tipo, canale, nome, prova MIDI, elimina).

Le zone si salvano in **disposizioni con nome** (menu Modalità DJ › Disposizione), una per ogni skin o vista
dell'app DJ: puoi passare da una all'altra, salvarne una copia con un nuovo nome, crearne una vuota,
rinominarla, eliminarla ed esportarla o importarla da file (per portarla su un altro Mac).

#### Mappa pronta per VirtualDJ

TouchMac include una mappa per VirtualDJ con 38 controlli: per ogni deck Play, Cue, Sync, Carica brano,
8 pad, Volume, EQ alti/medi/bassi, Filtro e Pitch, più Crossfader e Volume master.

1. Menu di TouchMac › Modalità DJ › **Installa mappa per VirtualDJ…** (copia i file nelle cartelle
   `Devices` e `Mappers` di VirtualDJ, di solito in `~/Library/Application Support/VirtualDJ`; non tocca le tue mappe).
2. Riavvia VirtualDJ. In Impostazioni › Controllers compare **"TouchMac DJ"**.
3. In **Modifica zone DJ**, disegna una zona sopra un controllo e scegli **Controllo VirtualDJ › Deck 1 › Play / Pausa**
   (e così via). Non serve fare "Learn".

I file della mappa sono anche in `Resources/VirtualDJ/` e si rigenerano con `python3 scripts/make_vdj_map.py`.

Provato con: Acer UT241Y (controller Melfas "LGDisplay Incell Touch", USB 1FD2:8103, 10 dita).
Dovrebbe funzionare con qualunque touch screen HID conforme a Windows (Digitizer / Touch Screen).

## Installazione

1. Scarica `TouchMac-<versione>.pkg` dalla pagina *Releases* e aprilo.
   Il pacchetto non è autenticato da Apple, quindi la prima volta macOS lo blocca: vai in
   **Impostazioni di Sistema › Privacy e sicurezza** e premi **Apri comunque**
   (oppure clic destro sul pacchetto › Apri).
2. Apri **TouchMac** da Applicazioni: nella barra dei menu compare l'icona.
3. Concedi il permesso **Accessibilità** (Impostazioni › Privacy e sicurezza › Accessibilità).
   Se macOS lo chiede, concedi anche **Monitoraggio input**. Poi chiudi e riapri TouchMac.
4. Dal menu: **Calibra schermo**, e se vuoi **Avvia al login**.

> Se sul Mac è installato un altro driver touch (per esempio UPDD), va disinstallato:
> altrimenti si prende il monitor in esclusiva e TouchMac non lo vede.

## Compilare dai sorgenti

Serve Xcode (o i Command Line Tools).

```bash
./build.sh        # crea build/TouchMac.app (Intel + Apple Silicon)
./make_pkg.sh     # crea dist/TouchMac-<versione>.pkg
```

`build.sh` firma con il primo certificato "Apple Development" presente nel portachiavi, se c'è.
Così il permesso Accessibilità resta valido anche dopo una ricompilazione.
`make_pkg.sh` invece usa una firma "ad hoc", perché il nome del certificato di sviluppo contiene l'email
dello sviluppatore. Per firmare il pacchetto con un certificato: `TOUCHMAC_SIGN="nome" ./make_pkg.sh`.
La versione si trova nel file `VERSION`.

Le icone si rigenerano con `python3 scripts/make_icons.py Resources` (servono `cairosvg` e `pillow`).

## Struttura

- `Sources/HIDDescriptor.swift` legge il descrittore HID (posizione di X, Y, dita).
- `Sources/TouchDevice.swift` apre il monitor con IOHIDManager e assembla i "frame" di dita.
- `Sources/Gestures.swift` è il motore dei gesti.
- `Sources/Synth.swift` genera gli eventi macOS (mouse, scorrimento, zoom, tasti).
- `Sources/Calibration.swift` gestisce la mappatura sensore → schermo e la calibrazione.
- `Sources/DJZones.swift` e `Sources/MIDIOut.swift` gestiscono la modalità DJ (zone e MIDI virtuale).
- `Sources/Keyboard.swift` contiene la tastiera a schermo e l'apertura automatica.
- `Sources/main.swift` contiene l'app nella barra dei menu e le impostazioni.

## Autore e licenza

Autore: **SeppanG**. Creato con l'aiuto di Claude. Licenza MIT, vedi [LICENSE](LICENSE).

TouchMac non è affiliata ad Anthropic. Claude e il suo simbolo sono marchi di Anthropic.
