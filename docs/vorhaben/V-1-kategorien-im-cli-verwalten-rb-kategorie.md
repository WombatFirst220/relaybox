<!-- relaybox-doku: vorhaben=66D38D61-B9ED-41CC-ABF7-FB56BD9B61F9 stand=2026-12-20T19:39:04Z pruefsumme=8a5fc09a57c39f4d -->
# V-1 · Kategorien im CLI verwalten (rb kategorie …)

- **Feature:** –
- **Stand:** 20.12.2026 · Fertig · nicht geprüft
- **Dokumentiert mit:** Claude Code

## Ziel
Bisher ließen sich Kategorien der Seitenleiste nur in der Mac-App bearbeiten (per Rechtsklick). Mit `rb kategorie …` geht das jetzt auch im Terminal, unter macOS, Linux und Windows gleich. Der Befehl soll in dieselbe Datei schreiben wie die App (`organize.json › categories` im Pool) und dabei denselben Weg nehmen (`TaskPool.updateOrganization`). Dazu gehören die Hilfe, die README und Tests.

## Fachliche Beschreibung
Kategorien gelten für alle Rechner, weil sie im Pool liegen. Die Befehle:

- `rb kategorie` (auch `liste`, `list`, `zeigen`, `show`) zeigt jede Kategorie mit ihren Projekten. Danach folgt die Zeile „Ohne Kategorie“ mit den Projekten, die keiner Kategorie angehören. Projekte, die nicht mehr in der Projektliste stehen (zum Beispiel archivierte), erscheinen dabei nicht. Gibt es keine Kategorien, nennt `rb` den Befehl zum Anlegen. Das Anzeigen gilt als reiner Lese-Befehl.
- `rb kategorie neu <Name>` (auch `new`, `anlegen`) legt eine Kategorie an. Der Name darf aus mehreren Wörtern bestehen, aber keinen Zeilenumbruch enthalten und nicht leer sein. Gibt es den Namen schon (Groß- und Kleinschreibung zählt nicht), legt `rb` nichts an und weist darauf hin.
- `rb kategorie <Projekt> <Name>` legt ein Projekt in eine Kategorie. Stand es schon in einer anderen, wird es verschoben: Ein Projekt steht immer in höchstens einer Kategorie. Das Projekt wird wie bei anderen Befehlen über seinen Namen gefunden. Bei der Kategorie zählt Groß- und Kleinschreibung nicht.
- `rb kategorie <Projekt>` ohne Namen nimmt das Projekt aus seiner Kategorie heraus.
- `rb kategorie entfernen <Name>` (auch `remove`, `löschen`, `loeschen`) entfernt eine Kategorie. Ihre Projekte bleiben erhalten und stehen danach ohne Kategorie da.

Ist eine Kategorie unbekannt, bricht `rb` ab, ohne etwas zu ändern, und nennt die vorhandenen Kategorien. Beim Zuordnen schlägt es zusätzlich `rb kategorie neu <Name>` vor. Ist nichts zu tun (das Projekt steht schon dort oder in keiner Kategorie), sagt `rb` das und schreibt nichts. Als Befehlsname gehen auch `kategorien` und `category`.

## Technische Umsetzung
- **Kern:** Die Logik steht in `CategoryEdit` (`Sources/RelayboxCore/CategoryEdit.swift`) als reine Funktionen und lässt sich deshalb ohne Pool testen:
  - `parse` macht aus den Wörtern nach `kategorie` einen `Call` (`.list`, `.create`, `.remove`, `.assign(project:category:)`). Alle Wörter nach dem ersten werden zu einem Namen zusammengefügt.
  - `apply` wendet einen `Call` auf eine `Organization` an und gibt den Satz fürs Terminal zurück. Ist der Aufruf nicht ausführbar, wirft es `CategoryEdit.Failure`, ohne die `Organization` zu verändern.
  - `index(of:in:)` sucht Kategorien ohne Rücksicht auf Groß- und Kleinschreibung.
  - `overview` baut die Zeilen der Übersicht.
  - `usage` liefert die Kurzformen für die Befehlsliste.
- **`rb`:** `RBMain` gibt `kategorie`/`kategorien`/`category` an `WorkflowCommands.categoryCommand` weiter.
  - Beim Zuordnen löst `rb` den Projektnamen vorher über `ctx.namedProject` auf.
  - Geschrieben wird mit `ctx.pool.updateOrganization { … CategoryEdit.apply … }`. Die Änderung wird also auf die frisch gelesene Datei angewandt, und andere Schlüssel in `organize.json` (z. B. `cli`) bleiben erhalten.
  - Scheitert das Speichern, erscheint „Kategorien nicht gespeichert: …“.
- **Argumente:** In `CLIArguments` gilt `rb kategorie` ohne Wort oder mit `liste`/`list`/`zeigen`/`show` als Lese-Befehl (`isReadOnly`). `carriesBacklogAfterwards` schließt `kategorie` aus: Der Befehl ändert keine Vorhaben, deshalb überträgt `rb` danach keine gemeinsamen Backlogs. Der Befehl steht in der Befehlsliste (`CLICommand`) mit Kurzbeschreibung.
- **Hilfe und README:** `CLIHelp` und die README haben je drei neue Zeilen zu `rb kategorie`.
- **Tests:** `CategoryEditTests` prüft:
  - das Zerlegen der Argumente einschließlich der Fehlerfälle;
  - das Anlegen (gleicher Name ohne Rücksicht auf Groß- und Kleinschreibung, leerer Name, Zeilenumbruch);
  - das Verschieben und Herausnehmen (das Projekt steht danach in genau einer Kategorie);
  - dass eine unbekannte Kategorie nichts verändert und der Fehlersatz die vorhandenen Kategorien nennt;
  - dass beim Entfernen die Projekte erhalten bleiben;
  - dass die Übersicht nur gelistete Projekte zeigt;
  - einen Durchlauf über einen echten `TaskPool` in einem Temp-Ordner.

## Betroffene Dateien
Nicht sicher zuordenbar – die Arbeit an diesem Vorhaben begann, bevor Relaybox den Ausgangsstand vermerkt hat.

- `Sources/RelayboxCore/CategoryEdit.swift` – Neu: Argumente zerlegen, Änderung anwenden, Übersicht bauen und Fehlersätze bilden, alles als reine Funktionen.
- `Sources/rb/WorkflowCommands.swift` – `categoryCommand`: zeigt die Übersicht oder schreibt über `TaskPool.updateOrganization`.
- `Sources/rb/RBMain.swift` – Leitet `kategorie`/`kategorien`/`category` an `categoryCommand` weiter.
- `Sources/RelayboxCore/CLIArguments.swift` – Eintrag in der Befehlsliste, Lese-Befehl-Einordnung und Ausschluss vom Übertragen danach.
- `Sources/RelayboxCore/CLIHelp.swift` – Drei Zeilen zu `rb kategorie` in `rb hilfe`.
- `README.md` – Drei Zeilen zu `rb kategorie` in der Befehlsübersicht.
- `Tests/RelayboxCoreTests/CategoryEditTests.swift` – Neu: Tests für Zerlegen, Anlegen, Zuordnen, Entfernen, Übersicht und den Weg über den Pool.

## Prüfergebnisse
Keine Prüfung vermerkt.

## Abnahmekriterien
Keine.

## Offene Punkte
- **Keine Belege:** Das Vorhaben hat weder Abnahmekriterien noch Prüfergebnisse, und es ist nicht vermerkt, mit welcher KI gebaut wurde.
- **Entfernen nur im Terminal:** In der Mac-App (`App/Mac/RelayboxStore.swift`) gibt es nur `addCategory` und `assignProject`. Eine Kategorie entfernen kann man dort nicht. `rb kategorie entfernen` kann also mehr als die App, obwohl „Mac-App = 1:1 Spiegel der CLI“ gilt.
- **App nutzt `CategoryEdit` nicht:** Die App benutzt das neue `CategoryEdit` nicht, sondern hat eigene Logik. Ein Unterschied: `assignProject` sucht den Kategorienamen mit genauer Schreibweise, `rb` ohne Rücksicht auf Groß- und Kleinschreibung. Ob die App auf `CategoryEdit` umgestellt werden soll, ist nicht festgehalten.
- **Kein Umbenennen:** Weder `rb` noch die App können eine Kategorie umbenennen, und auch die Reihenfolge der Kategorien lässt sich nicht ändern.
- **Andere Systeme ungeprüft:** Es gibt keinen eigenen Test, der `rb kategorie` von Anfang bis Ende im Terminal oder unter Linux/Windows prüft (etwa im Rauchtest `scripts/rauchtest-windows.ps1`). Belegt ist nur, dass die reine Logik und `updateOrganization` dieselbe Grundlage nutzen.
- **Fehlende Tests für die Zuordnung der Befehle:** Dass `isReadOnly`/`carriesBacklogAfterwards` den Befehl `kategorie` richtig einordnen, prüft kein Test speziell.
