# NeoBar

Eine kleine native Erweiterung für die Touch Bar des MacBook Pro. [English version](README.md)

> **Frühe Version.** Sie läuft auf einem 13-Zoll-MacBook-Pro (M2) mit macOS 26.6. Andere Macs sind ungetestet.

## Was sie kann

- **Männchen:** Ein kleiner Blumentopf zeigt, ob Claude nachdenkt, arbeitet, fertig ist oder auf dich wartet. Langes Drücken öffnet die Steuerung.
- **Projekt auf einen Blick:** Jedes Projekt hat seine eigene Farbe. Ändert sich etwas, färbt sich der Topf und zeigt kurz den Projektnamen und den Stand. Fragt Claude dich etwas, bleibt das stehen, bis du geantwortet hast.
- **Alle Chats:** Antippen zeigt eine Taste je laufender Claude-Code-Sitzung auf diesem Mac, mit Projekt und Chat-Titel, falls es einen gibt. Ein Tipp darauf soll den Chat öffnen, das ist noch ungetestet. Läuft nichts, öffnet das Männchen die Claude-App. Sitzungen in der Cloud oder auf anderen Rechnern erscheinen nicht.
- **Helligkeit und Lautstärke:** Zieh seitlich über das Männchen. Links beginnen regelt die Helligkeit, rechts die Lautstärke. Es öffnet sich ein bunter Slider mit einem Gesicht, das mitmacht. Neu, die Geste wird noch getestet.
- **Steuerung:** Beide Slider, Medientasten und Screenshot in einer Leiste. Ein Tipp auf den Lautstärke-Slider schaltet stumm. Apples eigene Tasten für Helligkeit, Lautstärke und Screenshot lassen sich im Menü ausblenden. Dann sitzt eine kleine Kamera neben dem Männchen, die dieselbe Screenshot-Leiste öffnet. Beim Beenden holt NeoBar Apples Tasten zurück.
- **Claude-Leiste:** Neuer Chat, neue Code-Sitzung, Stopp und ein Zeichen je laufender Sitzung, solange die Claude-App vorn ist. Daneben stehen deine Claude-Limits mit Prozent und Ende. Stopp ist noch ungetestet.
- **Vibration:** Der Motor im Trackpad klickt beim Antippen. Im Menü abschaltbar.
- **Nutzung:** Zeigt, wie viel deiner Claude-Limits verbraucht ist. Braucht das Zusatzmodul unten.
- **Wortvorschläge:** Drei Wörter beim Tippen, auf deinem Mac berechnet. Noch ein Test und deshalb ausgeschaltet. Einschalten im Menü unter „Wortvorschläge (Test)“.
- **Musik:** Spotify und Apple Music. Gebaut, mit echter Wiedergabe noch ungetestet. YouTube Music über eine kleine Chrome-Erweiterung, in echtem Chrome noch ungetestet.

Touch-Bar-Tasten anderer Apps funktionieren weiter. Eine offene NeoBar-Leiste verdeckt sie, nach dem Schließen sind sie wieder da.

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
