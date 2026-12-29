# NeoBar

Eine kleine native Erweiterung für die Touch Bar des MacBook Pro. [English version](README.md)

> **Frühe Version.** Sie läuft auf einem 13-Zoll-MacBook-Pro (M2) mit macOS 26.6. Andere Macs sind ungetestet.

## Was sie kann

- **Männchen:** Ein kleiner Blumentopf ganz rechts zeigt, ob Claude nachdenkt, arbeitet, fertig ist oder auf dich wartet, und wie viel deiner Limits verbraucht ist. Antippen wechselt zwischen der NeoBar-Leiste und den Tasten der App davor, NeoBar merkt sich das je App. Langes Drücken öffnet Claude.
- **Projekt auf einen Blick:** Jedes Projekt hat seine eigene Farbe. Ändert sich etwas, färbt sich der Topf und zeigt kurz den Projektnamen und den Stand. Fragt Claude dich etwas, bleibt das stehen, bis du geantwortet hast.
- **Helligkeit und Lautstärke:** Große bunte Tasten mit Gesichtern. Antippen öffnet den Slider, halten und ziehen stellt direkt ein, mit Vibration bei jeder Stufe. Oben am Bildschirm läuft Apples eigene Anzeige live mit. Danach gleitet der Slider weich in seine Taste zurück. Ein Tipp auf den Lautstärke-Slider schaltet stumm.
- **Musikkarte:** Ein Tipp zieht sie über die Chats auf, mit Zurück, Weiter und dem Fortschritt des Songs. Helligkeit, Lautstärke und Kamera bleiben daneben erreichbar.
- **Kamera:** Öffnet die Screenshot-Leiste von macOS.
- **Alle Chats:** Links steht eine Taste je laufender Claude-Code-Sitzung auf diesem Mac. Ein Tipp darauf soll den Chat öffnen, das ist noch ungetestet. Sitzungen in der Cloud oder auf anderen Rechnern erscheinen nicht. In der Claude-App stehen dort Neuer Chat, neue Code-Sitzung, Stopp (ungetestet) und deine Limits, wenn Platz ist.
- **Apples Tasten:** Helligkeit, Lautstärke und Screenshot von Apple lassen sich im Menü ausblenden. Beim Beenden holt NeoBar sie zurück.
- **Vibration:** Der Motor im Trackpad klickt beim Antippen. Im Menü abschaltbar.
- **Nutzung:** Zeigt, wie viel deiner Claude-Limits verbraucht ist. Braucht das Zusatzmodul unten.
- **Wortvorschläge:** Drei Wörter beim Tippen, auf deinem Mac berechnet. Noch ein Test und deshalb ausgeschaltet. Einschalten im Menü unter „Wortvorschläge (Test)“.
- **Musik:** Spotify und Apple Music. Gebaut, mit echter Wiedergabe noch ungetestet. YouTube Music läuft über eine kleine Chrome-Erweiterung.

Die NeoBar-Leiste verdeckt die Touch-Bar-Tasten anderer Apps. Ein Tipp aufs Männchen holt sie nach vorn.

## Installieren

Du brauchst macOS 26 und die Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/johannesjk/neobar.git
cd neobar
Scripts/build-app.sh
open build/NeoBar.app
```

NeoBar sitzt oben in der Menüleiste, dort findest du alle Einstellungen.

**Freigaben:** Wortvorschläge und Stopp brauchen die Bedienungshilfen. Die Wiedergabetasten und das Cover aus Apple Music brauchen die Automation. Nach jedem Neubau musst du beides erneut erlauben.

**Nutzungszahlen (optional):** `Tools/claude-hooks/install.sh` legt ein Modul in `~/.claude/skills/touchbar-usage` an. Es läuft in jeder neuen Claude-Code-Sitzung mit und schreibt nur die gemeldete Auslastung in eine lokale Datei. Entfernen: `Tools/claude-hooks/uninstall.sh`.

**YouTube Music (optional):**

1. `Tools/ytmusic-host/install.sh` ausführen. Das legt ein kleines Hilfsprogramm in `~/Library/Application Support/NeoBar` ab und meldet es bei Chrome an.
2. In dem Chrome-Profil, das du für YouTube Music nutzt, `chrome://extensions` öffnen und den Entwicklermodus einschalten.
3. „Entpackte Erweiterung laden“ anklicken und den Ordner `Extension` wählen. Er muss danach dort liegen bleiben.
4. YouTube Music neu laden.

Die Erweiterung läuft nur auf `music.youtube.com`. Entfernen: `Tools/ytmusic-host/uninstall.sh` ausführen und auf `chrome://extensions` „Entfernen“ anklicken.

**Siri-Knopf (optional):** `Scripts/siri-button.sh hide` blendet ihn aus, `Scripts/siri-button.sh show` holt ihn zurück.

## Alles rückgängig machen

1. Falls im NeoBar-Menü „Apples Tasten ausblenden“ angehakt ist, den Haken entfernen.
2. Im Menü „Beenden und Touch Bar zurückgeben“ wählen. Alle NeoBar-Tasten verschwinden sofort.
3. Falls benutzt: `Scripts/siri-button.sh show` und `Tools/claude-hooks/uninstall.sh` ausführen, dazu die YouTube-Music-Erweiterung wie oben entfernen.
4. `NeoBar.app` in den Papierkorb legen.

NeoBar ändert keine Systemdateien.

## Datenschutz, Strom und Grenzen

- Was du tippst, wird nie gespeichert. Passwortfelder und Terminals werden nicht gelesen. NeoBar selbst stellt keine Netzwerkanfragen. Die YouTube-Music-Erweiterung lädt bei Bedarf das Cover von der Adresse, die die Seite nennt.
- Im Leerlauf etwa 0,01 % CPU und 16 MB Speicher, gemessen über 30 Sekunden auf einem M2. Beim Tippen ist die fertige App noch nicht gemessen.
- NeoBar nutzt inoffizielle Apple-Schnittstellen. Ein macOS-Update kann sie unbrauchbar machen.

NeoBar ist ein unabhängiges Projekt und gehört weder zu Apple noch zu Anthropic. Eine Lizenz ist noch nicht festgelegt.
