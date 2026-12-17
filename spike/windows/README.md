# Windows-Spike (RF-35) – zum Wegwerfen

Hier liegt der Spike aus RF-35 (`docs/featureplan.md`, Stapel C): kleine Proben, die auf einem Windows-Rechner der
GitHub-CI beantworten, was sich auf dem Mac und unter Linux nicht klären lässt. Nichts davon gehört zu Relaybox selbst.
Sobald der Job `test-windows` in `ci.yml` läuft (RF-36d) und die Ergebnisse im Featureplan stehen, kommt dieser Ordner
samt `.github/workflows/windows-spike.yml` wieder weg.

- **Wann läuft er?** Der Job „Windows-Spike“ startet bei jedem Hochladen auf einen Zweig `spike/windows…` oder
  `umsetzung/…`. Auf GitHub lässt er sich auch von Hand starten, sobald die Datei auf `main` liegt.
- **Was tut er?** Er baut `RelayboxCore`, `rb` und die Tests und hält jede Fehlermeldung fest. Danach übersetzt und
  startet `run-spike.ps1` die Proben in `proben/`: je Frage (a) – (l) ein eigenes kleines Programm. So verdirbt eine
  Probe, die sich nicht übersetzen lässt, keine andere – und „lässt sich nicht übersetzen“ ist selbst eine Antwort.
  `statisch/` ist ein kleines Programm mit Foundation für die Frage (e).
- **Wo stehen die Ergebnisse?** In der Zusammenfassung des Laufs und im Artefakt `windows-spike`:
  `ergebnisse.md` (Tabelle: Frage · Ergebnis · betroffene Karte), dazu die Protokolle und `fehler-*.txt`.
  Die Tabelle wird von Hand in den Featureplan übernommen („Ergebnisse des Windows-Spikes“).
- **Nicht auf dem eigenen Rechner starten:** `run-spike.ps1` legt Laufwerksbuchstaben an (`subst`, `net use`) und gibt
  einen Temp-Ordner im Netz frei (am Ende wieder entfernt). Das ist nur für den Wegwerf-Rechner der CI gedacht.
