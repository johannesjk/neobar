# NeoBar

Eine kleine native Erweiterung für die Touch Bar des MacBook Pro. [English version](README.md)

> **Frühe Version.** Sie läuft auf einem 13-Zoll-MacBook-Pro (M2) mit macOS 26.6. Andere Macs sind ungetestet.

![Die Leiste mit Projekten, Lautstärke-Slider, Musik, Wetter, den nächsten Stunden und einem Video im Vollbild, gezeichnet mit Beispielinhalten](Design/leiste.png)

![Das Männchen in allen Stimmungen, mit Beispielzahlen](Design/claude-figur.png)

Die sieben Designs mit je vier Zeilen: Verspielt, Schlicht, Punkte, Linie, Licht, Farbiges Glas und Klares Glas. Gezeichnet mit Beispielinhalten und einem neutralen Zeichen statt des Claude-Symbols.

![Die sieben Designs mit Projekten, Slider, Wetter und der Ansicht für Pixel Buds](Design/designs.png)

## Was sie kann

- **Männchen:** Ein kleiner Blumentopf ganz rechts zeigt, ob Claude nachdenkt, arbeitet, fertig ist oder auf dich wartet, und wie viel deiner Limits verbraucht ist. Antippen wechselt zwischen der NeoBar-Leiste und den Tasten der App davor, NeoBar merkt sich das je App. Die Leiste zieht sich dabei ins Männchen zurück und klappt wieder aus ihm heraus. Langes Drücken zeigt alle laufenden Chats.
- **Projekt auf einen Blick:** Jedes Projekt hat seine eigene Farbe. Ändert sich etwas, färbt sich der Topf und zeigt kurz den Projektnamen und den Stand. Fragt Claude dich etwas, bleibt das stehen, bis du geantwortet hast.
- **Helligkeit und Lautstärke:** Große bunte Tasten mit Gesichtern. Antippen öffnet den Slider, halten und ziehen stellt direkt ein, mit Vibration bei jeder Stufe. Oben am Bildschirm läuft Apples eigene Anzeige live mit. Der Slider öffnet sich an Ort und Stelle, alles andere rückt zusammen und danach wieder auseinander. Ein Tipp auf das Gesicht schließt ihn, ein Tipp daneben schaltet die Lautstärke stumm. Ziehst du die Helligkeit deutlich über das linke Ende hinaus, geht das Display ganz aus. Ein Tipp auf die Sonne oder ein Zug nach rechts macht es wieder hell.
- **Musikkarte:** Der Hintergrund ist das weichgezeichnete Albumcover. Ein Tipp zieht die Karte auf: mit Zurück, Weiter und einer Fortschrittslinie, die wie bei Android als Welle läuft und bei Pause glatt wird. Mit dem Finger lässt sich jede Stelle im Song ansteuern, mit Vibration. Der Pfeil ganz links, ein Tipp aufs Cover oder 12 Sekunden Ruhe schließen sie wieder.
- **Kamera:** Öffnet die Screenshot-Leiste von macOS.
- **Projekte:** Links steht eine Taste je Claude-Projekt, in dem auf diesem Mac eine Claude-Code-Sitzung läuft. Arbeitende stehen vorne, wartende sind größer. Hat ein Projekt mehrere Chats, zeigt ein Tipp diese, sonst soll er den Chat direkt öffnen (noch ungetestet). Arbeitet nichts, stehen dort deine Limits. Chats ohne Projekt tragen den Namen ihres Ordners. Sitzungen in der Cloud oder auf anderen Rechnern erscheinen nicht.
- **Uhrzeit und Wetter:** Ist die Claude-App nicht im Vordergrund, steht links statt der Projekte die Uhrzeit mit dem Wetter. Ein Tipp zeigt die nächsten Stunden. Projekte, die auf dich warten, bleiben daneben sichtbar. Bei niedrigem Akku steht dort die Restzeit. Den Ort legst du im Menü fest. Das Wetter kommt von [Open-Meteo.com](https://open-meteo.com), abgefragt höchstens alle 30 Minuten und nur solange es zu sehen ist. Übertragen werden der eingegebene Ortsname und auf etwa zehn Kilometer gerundete Koordinaten.
- **Termine:** Ab 30 Minuten vor einem Termin steht dort ein Countdown statt des Wetters, bis fünf Minuten nach Beginn. Ein Tipp öffnet den Termin in Apples Kalender. Im Menü einschalten, macOS fragt dann nach dem Kalenderzugriff. Die Termine bleiben auf deinem Mac.
- **Design:** Im Menü unter „Design“ wählst du zwischen „Verspielt“ mit den kleinen Figuren, „Schlicht“ mit weißen Symbolen auf Grau, „Punkte“, wo alles ohne Kacheln aus kleinen Leuchtpunkten auf Schwarz besteht, „Linie“ mit Schrift auf Schwarz und einer leuchtenden Linie darunter, die Zustand, Pegel und Fortschritt zeigt, „Licht“, wo farbiges Licht vom unteren Rand der Leiste aufsteigt, „Farbiges Glas“ mit Glastropfen über einem dunklen Farbverlauf, Pegeln als Flüssigkeit und einer Linse auf den Reglern, dessen Tropfen in Bewegung zusammenlaufen, abreißen und nachfedern, und „Klares Glas“ mit denselben Tropfen auf Schwarz und Farbe nur am Rand. Bei „Schlicht“, „Linie“, „Licht“ und beiden Glas-Designs steht statt des Blumentopfs das Claude-Symbol, gelesen aus der Claude-App auf deinem Mac. Ohne sie steht dort ein neutrales Zeichen.
- **Pixel Buds:** Läuft auf demselben Mac die eigene Menüleisten-App [Muschel](https://github.com/johannesjk/muschel) und sind die Ohrhörer verbunden, zeigt eine Taste ihren Akku. Ein Tipp öffnet eine Ansicht mit beiden Ohrhörern, dem Case und den Geräuschmodi. NeoBar selbst spricht nie mit den Ohrhörern. Neu und noch im Test.
- **Autostart:** „Beim Anmelden starten“ im Menü.
- **Apples Tasten:** Helligkeit, Lautstärke und Screenshot von Apple lassen sich im Menü ausblenden. Beim Beenden holt NeoBar sie zurück.
- **Vibration:** Der Motor im Trackpad klickt beim Antippen. Im Menü abschaltbar.
- **Nutzung:** Zeigt, wie viel deiner Claude-Limits verbraucht ist. Braucht das Zusatzmodul unten.
- **Wortvorschläge:** Drei Wörter beim Tippen, auf deinem Mac berechnet. Noch ein Test und deshalb ausgeschaltet. Einschalten im Menü unter „Wortvorschläge (Test)“.
- **Musik:** Spotify und Apple Music. Gebaut, mit echter Wiedergabe noch ungetestet. YouTube Music läuft über eine kleine Chrome-Erweiterung.
- **YouTube-Videos:** Über dieselbe Erweiterung, neu und noch im Test. Ein Tipp auf die Karte oder das Vollbild öffnet das Video über die ganze Leiste. Die Zeitleiste zeigt Kapitel als Lücken und die meistgesehenen Stellen als Hügel. Beim Ziehen siehst du Bild und Kapitel der Stelle. Dazu 10 Sekunden vor und zurück, Untertitel, Tempo, Restzeit und wann das Video endet. Im Vollbild bleiben Helligkeit und Lautstärke daneben stehen.

Die NeoBar-Leiste verdeckt die Touch-Bar-Tasten anderer Apps. Ein Tipp aufs Männchen holt sie nach vorn. Öffnest du Kontrollzentrum oder Spotlight, nimmt macOS der Leiste den Platz weg. NeoBar zeigt sie solange über die ganze Breite, damit alles bedienbar bleibt.

## Installieren

Du brauchst macOS 26 und die Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/johannesjk/neobar.git
cd neobar
Scripts/build-app.sh
open build/NeoBar.app
```

NeoBar sitzt oben in der Menüleiste, dort findest du alle Einstellungen.

**Freigaben:** Wortvorschläge und Stopp brauchen die Bedienungshilfen. Die Wiedergabetasten und das Cover aus Apple Music brauchen die Automation. Der Countdown braucht den Kalender. macOS bindet Freigaben an die Signatur: Liegt ein Codesignatur-Zertifikat namens „NeoBar“ im Schlüsselbund (ein selbst erstelltes genügt), überstehen sie einen Neubau. Ohne Zertifikat musst du sie danach erneut erlauben.

**Nutzungszahlen (optional):** `Tools/claude-hooks/install.sh` legt ein Modul in `~/.claude/skills/touchbar-usage` an. Es läuft in jeder neuen Claude-Code-Sitzung mit und schreibt nur die gemeldete Auslastung in eine lokale Datei. Entfernen: `Tools/claude-hooks/uninstall.sh`.

**YouTube und YouTube Music (optional):**

1. `Tools/ytmusic-host/install.sh` ausführen. Das legt ein kleines Hilfsprogramm in `~/Library/Application Support/NeoBar` ab und meldet es bei Chrome an.
2. In dem Chrome-Profil, das du für YouTube nutzt, `chrome://extensions` öffnen und den Entwicklermodus einschalten.
3. „Entpackte Erweiterung laden“ anklicken und den Ordner `Extension` wählen. Er muss danach dort liegen bleiben.
4. Offene YouTube-Seiten neu laden.

Nach einem Update von NeoBar dort auf den runden Pfeil der Erweiterung klicken und die YouTube-Seiten noch einmal neu laden.

Die Erweiterung läuft nur auf `music.youtube.com` und `www.youtube.com`. Entfernen: `Tools/ytmusic-host/uninstall.sh` ausführen und auf `chrome://extensions` „Entfernen“ anklicken.

**Siri-Knopf (optional):** `Scripts/siri-button.sh hide` blendet ihn aus, `Scripts/siri-button.sh show` holt ihn zurück.

## Alles rückgängig machen

1. Falls im NeoBar-Menü „Apples Tasten ausblenden“ angehakt ist, den Haken entfernen.
2. Im Menü „Beenden und Touch Bar zurückgeben“ wählen. Alle NeoBar-Tasten verschwinden sofort.
3. Falls angehakt, vorher im Menü „Beim Anmelden starten“ ausschalten. Später geht das in den Systemeinstellungen unter „Allgemein“ > „Anmeldeobjekte“.
4. Falls benutzt: `Scripts/siri-button.sh show` und `Tools/claude-hooks/uninstall.sh` ausführen, dazu die Chrome-Erweiterung wie oben entfernen.
5. `NeoBar.app` in den Papierkorb legen.
6. Einstellungen von NeoBar löschen: `defaults delete io.github.johannesjk.neobar`. Erst nach Schritt 1, denn dort liegt auch Apples gemerkte Tastenanordnung.
7. Freigaben entfernen: Systemeinstellungen > „Datenschutz & Sicherheit“, dort NeoBar unter Kalender, Bedienungshilfen und Automation.
8. Falls du ein Zertifikat „NeoBar“ angelegt hast: in der Schlüsselbundverwaltung löschen.

NeoBar ändert keine Systemdateien.

## Datenschutz, Strom und Grenzen

- Was du tippst, wird nie gespeichert. Wortvorschläge sind ab Werk aus. Eingeschaltet liest NeoBar den Text direkt vor dem Cursor. Geschützte Passwortfelder und gängige Terminal-Apps lässt es aus. Ein Terminal in einem Editor wie VS Code oder ein Passwort, das eine Seite im Klartext anzeigt, erkennt es nicht. Im Menü lassen sich die Vorschläge für jede App ausschalten.
- NeoBar öffnet die lokalen Sitzungsdateien und Verläufe von Claude Code. Daraus nutzt es den Status, Projekt- und Ordnernamen, Chat-Titel und die Kennungen zum Öffnen eines Chats. Fragen und Antworten werden weder behalten noch angezeigt. Die Namen von etwa 40 Projekten merkt es sich mit ihrer Farbe in den Einstellungen. Nichts davon verlässt deinen Mac.
- NeoBar selbst geht nur für das Wetter ins Netz und nur, wenn du einen Ort eingetragen hast. Die Chrome-Erweiterung lädt bei Bedarf das Cover von der Adresse, die die Seite nennt, und bei Videos das Vorschaubild und die kleinen Bilder zum Ziehen von YouTubes Bildserver. Was du schaust, geht nur an NeoBar auf diesem Mac und wird nicht gespeichert.
- NeoBar und Muschel verständigen sich über lokale Mitteilungen von macOS. Andere Apps auf deinem Mac können sie mitlesen und nachahmen. Darin stehen nur Akkustände, Geräuschmodus und ob ein Ohrhörer im Case liegt.
- Im Leerlauf etwa 0,01 % CPU und 16 MB Speicher, gemessen über 30 Sekunden auf einem M2. Beim Tippen ist die fertige App noch nicht gemessen.
- NeoBar nutzt inoffizielle Apple-Schnittstellen. Ein macOS-Update kann sie unbrauchbar machen. Auch Claudes Sitzungsdateien und die Links in die Claude-App sind nicht dokumentiert, ein Claude-Update kann die Projekttasten stören.

## Lizenz

[MIT](LICENSE). Sicherheitslücken bitte wie in [SECURITY.md](SECURITY.md) beschrieben melden.

NeoBar ist ein unabhängiges Projekt und gehört nicht zu Apple, Anthropic, Google oder Spotify. Claude und das Claude-Logo gehören Anthropic, das Logo ist nicht Teil dieses Repos. YouTube, YouTube Music und Pixel Buds sind Marken von Google. Alle anderen Produktnamen gehören ihren Inhabern.
