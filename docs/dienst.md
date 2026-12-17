# Relaybox-Dienst (`rb-dienst`) – optional

> **Stand:** Gerüst. Der Dienst entsteht gerade; die Abschnitte unten werden mit ihm gefüllt. Bis dahin gilt, was unter „Was ist der Dienst?“ steht.

## Was ist der Dienst?

`rb` und die Mac-App starten KI-Sitzungen nur, wenn du sie auslöst, und immer im Vordergrund – sie bauen nie von selbst. Wer möchte, dass freigegebene Vorhaben ohne eigenes Zutun gebaut werden, kann zusätzlich den **Relaybox-Dienst** betreiben:

- ein **getrenntes, freiwilliges Programm** (`rb-dienst`), nicht Teil von `rb` und nicht der App;
- läuft auf einem Server deiner Wahl (zum Beispiel in einem Linux-Container);
- ist **nur ein weiterer Rechner am Pool** – die Rechner sprechen nicht miteinander, auch nicht mit dem Dienst;
- baut nur in Projekten, die es **ausdrücklich erlauben**, und nur Vorhaben, die jemand dafür freigegeben hat;
- lässt das Ergebnis von einer KI eines **anderen Herstellers** prüfen (die Kreuz-Prüfung gilt auch hier), lädt einen eigenen Zweig hoch und übernimmt nie selbst – „Fertig“ setzt ein Mensch.

`rb` und die App zeigen den Zustand des Dienstes an, mehr nicht.

## Sicherheit

Wird mit dem Dienst ausführlich beschrieben. Schon jetzt gilt: Wer Vorhaben in einem erlaubten Projekt schreiben darf, lässt Code auf dem Server laufen. Die KI läuft als Benutzer des Dienstes und kann alles lesen, was dieser Benutzer lesen kann.

**KI und Modell im Dienst.** Der Dienst baut, prüft und dokumentiert mit der KI und dem Modell, die für die Rolle gelten – in dieser Reihenfolge: was beim Projekt für den Dienst eingestellt ist (`dienst.json`), dann die KI-Rollen und Modelle des Projekts im Pool des Dienstes, dann die Einstellung für alle Projekte, sonst der Standard der KI. Copilot baut im Dienst nie, und geprüft wird immer von einer KI eines anderen Herstellers. Weil `dienst.json` bei einem gemeinsamen Backlog jeder mit Schreibrecht ändern kann, legt der Betreiber in der lokalen Konfiguration des Servers fest, welche Modelle der Dienst überhaupt einer KI mitgeben darf:

```
MODELLE_ERLAUBT="sonnet,opus"    # Komma-Liste genauer Namen; leer = jedes
```

Steht dort etwas und ist für einen Lauf ein anderes Modell eingestellt, beginnt der Lauf nicht – das Vorhaben bekommt die Notiz „Das Modell „…“ ist auf diesem Dienst nicht erlaubt.“ Ohne eingestelltes Modell läuft die KI mit ihrem eigenen Standard; das ist immer erlaubt.

## Einrichten

Folgt mit dem Dienst.

## Anmelden

Folgt mit dem Dienst.

## Betrieb

Folgt mit dem Dienst.

## Störungen

Folgt mit dem Dienst.
