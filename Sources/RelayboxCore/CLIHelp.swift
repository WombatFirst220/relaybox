import Foundation

/// The text of `rb hilfe`: plain, without colours – `rb` makes the section titles bold.
public enum CLIHelp {
    public static func title(version: String) -> String { "Relaybox (rb \(version))" }

    public static let subtitle = "Git-Stand über mehrere Rechner · Projekt-Backlog · KI-Terminals"

    /// A line that starts a section (`  EINSTIEG`): two spaces, then an upper-case word.
    public static func isSectionTitle(_ line: String) -> Bool {
        line.hasPrefix("  ") && !line.hasPrefix("   ") && (line.dropFirst(2).first?.isUppercase ?? false)
    }

    public static let body = """

      EINSTIEG
        rb                             Cockpit mit Projekten & Backlog; ? zeigt dort alle Tasten
        rb <Projekt>                   Cockpit direkt in einem Projekt öffnen
        rb -p <Projekt> <Befehl>       Befehl für ein Projekt ausführen (sonst gilt der aktuelle Ordner)
        rb <Befehl> --help             Kurzhilfe zu einem Befehl

      STAND ZWISCHEN RECHNERN (ohne Rechner-Kopplung)
        rb sync [Projekt|--alle]       Neuesten Stand holen (auch gesicherte Arbeit desselben Branches)
        rb park [Projekt|--alle]       Offene Arbeit für die anderen Rechner sichern
        rb status                      Alle Projekte: Branch, geänderte Dateien, Stand, offene Vorhaben

      PROJEKT-BACKLOG
        rb ideen [--alle]              Offene Vorhaben des Projekts (--alle: alle Projekte und Eingang)
        rb neu "Titel" [-d "Text"]     Neue Idee anlegen (Bug: rb bug "Titel")
        rb show <V-Nr>                 Beschreibung, Kriterien, Anhänge & Prüfergebnis anzeigen
        rb kriterium <V-Nr> […]        Abnahmekriterien zeigen, anlegen (neu), abhaken (ab)
                                       und entfernen
        rb uebergabe <V-Nr> ["Text"]   Übergabe-Notiz zeigen oder festhalten (Stand · offen · nächste
                                       Schritte) – die nächste Sitzung und die Prüfung bekommen sie mit
        rb fertig <V-Nr> […]           Vorhaben als Fertig markieren (auch mehrere)
        rb zuordnen <V-Nr> <Projekt>   Idee aus dem Eingang einem Projekt geben

      KI-ARBEIT & QUALITÄT
        rb start [V-Nr|"Auftrag"]      KI auswählen und im Projektordner starten
        rb claude|codex|agy|copilot [V-Nr|"Auftrag"]
                                       Diese KI direkt starten (danach zurück in rb)
        rb weiter <V-Nr>               Letzte KI-Sitzung des Vorhabens auf diesem Rechner fortsetzen
                                       (claude, codex, agy; rb start fragt bei derselben KI von selbst)
        rb verbrauch                   Was von den KI-Abos noch übrig ist (agy, codex; Claude: /usage)
        rb meldungen [an <Adresse>|aus|test]
                                       Meldung aufs Handy, wenn eine KI länger gearbeitet hat und wartet
                                       (z. B. ein ntfy-Thema; Claude Code und Codex)
        rb vorschlagen                 KI schlägt Ideen fürs Backlog vor
        rb ausarbeiten <V-Nr>          Idee ausarbeiten, ggf. in Feature + Vorhaben teilen
        rb pruefen [V-Nr] [--auto]     Zweit-KI eines anderen Herstellers prüft die Änderungen
                                       (--auto: bei bestandener Prüfung gleich als Fertig markieren)
        rb design <V-Nr>               UI-Entwurf erstellen (codex, agy oder claude-design)
        rb bild "Beschreibung"         Bild/Asset erstellen (codex, agy oder claude-design)
        rb release [Version]           Neue Fassung veröffentlichen (die KI übernimmt den Ablauf)
        rb doku [<V-Nr|F-Nr>]          Doku ansehen oder von der Doku-KI schreiben lassen
                                       (zeigen <V-Nr|F-Nr> · auffrischen · ordner <Ordner> ·
                                       wann fragen|immer|nie)
        rb antriebe [-p <Projekt>]     KI, Modell und Rechte je Rolle (-p: was in einem Projekt gilt)
        rb antriebe setzen <Rolle> <KI>
                                       KI je Rolle (-p: nur für ein Projekt; wie-alle: wieder wie alle)
                                       Rolle: bauen|planen|pruefen · KI: claude|codex|agy|copilot
                                       design: codex|agy|claude-design · doku: claude|codex|agy|bau-ki
        rb antriebe modell <Rolle> <Modell>
                                       Modell je Rolle (-p: nur für ein Projekt; standard: das der KI)
        rb antriebe modelle [<KI>]     Vorschläge für Modellnamen je KI (agy: auch die Liste von agy)
        rb antriebe rechte <Rolle> <Stufe>
                                       Rechte je Rolle (-p: nur für ein Projekt): standard|lesen|
                                       aenderungen|voll · Rolle: bauen|planen|design
        rb antriebe setzen auto-merge|pruef-befehle an|aus
                                       Nach bestandener Prüfung gleich als Fertig markieren ·
                                       Prüf-KI darf Befehle (z. B. Tests) ausführen

      RELAYBOX-DIENST (optional – baut freigegebene Vorhaben auf einem Server)
        rb dienst                      Dienste im Pool: was sie bauen, ob sie sich melden, Läufe heute
        rb dienst zeigen               Was im Projekt gilt: erlaubte Dienste, KI, Modell, Ergebnis
        rb dienst erlauben <Dienst>    Dem Dienst das Bauen im Projekt erlauben (sperren: verbieten)
        rb dienst sperren <Dienst>     Dem Dienst das Bauen im Projekt wieder verbieten
        rb dienst ausliefern an|aus <Dienst>
                                       Nach bestandener Prüfung den Befehl ausführen lassen, der auf dem
                                       Server hinterlegt ist
        rb dienst ki bauen|pruefen|doku <KI|standard>
                                       KI des Dienstes im Projekt (standard: die KI aus rb antriebe)
        rb dienst modell <Projekt> bauen|pruefen|doku <Modell|standard>
                                       Modell des Dienstes im Projekt (standard: das aus rb antriebe)
        rb dienst doku an|aus          Nach bestandener Prüfung die Doku schreiben lassen (Vorgabe: an)
        rb dienst ziel vorschlag|zweig Vorschlag zum Übernehmen anlegen oder nur den Zweig hochladen
        rb dienst abbrechen <V-Nr>     Laufenden Bau abbrechen (der Zwischenstand wird gesichert)
        rb freigeben <V-Nr> [--dienst <Name>]
                                       Zum Bauen freigeben (--zurueck: Freigabe zurücknehmen)
                                       Die Tagesgrenze stellt nur der Server ein (rb-dienst laeufe).

      EINRICHTUNG
        rb projekt add [Pfad]          Git-Projekt in Relaybox aufnehmen
        rb projekt entfernen <Projekt> Projekt aus Relaybox nehmen (Ordner und Backlog bleiben)
        rb projekt backlog [Projekt]   Zeigt, wo das Backlog liegt
                                       (privat im Pool | gemeinsam im Projekt-Repo)
        rb projekt backlog <Projekt> gemeinsam
                                       Backlog im Projekt-Repo führen – für alle, die daran arbeiten
        rb projekt backlog <Projekt> privat
                                       Backlog wieder nur im eigenen Pool führen
        rb kategorie                   Kategorien der Seitenleiste und ihre Projekte zeigen
        rb kategorie neu <Name>        Kategorie anlegen (entfernen <Name>: wieder entfernen)
        rb kategorie <Projekt> [Name]  Projekt in eine Kategorie legen (ohne Name: herausnehmen)
        rb pool [--details]            Pool-Ordner und Projekte-Ordner anzeigen (wo der Pool liegt)
        rb pool setzen <Pfad> [--projekte <Ordner>]
                                       Diesen Rechner mit einem Pool verbinden
        rb pool projekte <Ordner>      Ordner, in dem die Projekte auf diesem Rechner liegen
        rb pool umziehen <Zielpfad>    Pool in einen neuen Sync-Ordner umziehen
        rb pool importieren <Pfad>     Älteren roam/Signalbox-Pool einmalig übernehmen
        rb pool laden                  Dateien laden lassen, die nur online liegen
        rb rechner [Name]              Namen dieses Rechners zeigen oder ändern
        rb install                     rb in den Suchpfad bringen
                                       (macOS: Verknüpfung, Linux: Kopie, Windows: PATH-Eintrag)
        rb update                      Nachsehen, ob es eine neuere Fassung gibt

      ARCHIV (braucht gh, die GitHub CLI)
        rb archivieren <Projekt> [--ja]
                                       Projekt archivieren: auf GitHub privat schalten und archivieren,
                                       aus Relaybox nehmen (Backlog bleibt im Pool
                                       bzw. im Projekt-Repo, nur noch lesbar),
                                       Ordner in den Papierkorb
        rb archiv                      Archivierte GitHub-Repos anzeigen (Relaybox-Projekte markiert)
        rb reaktivieren <Name|owner/repo>
                                       Wieder aktivieren: Projekt & Backlog kommen zurück;
                                       Relaybox ändert die Sichtbarkeit nicht
                                       (ein privat geschaltetes Repo bleibt privat)

      OPTIONEN
        -p, --projekt <Name>           Projekt wählen, statt des Ordners, in dem du stehst
        --mit <KI>                     KI für diesen Aufruf (vorschlagen, ausarbeiten, pruefen, design,
                                       bild, release, doku; design und bild: codex|agy|claude-design)
        --modell <Modell>              Modell nur für diesen Aufruf (start, claude|codex|agy|copilot,
                                       vorschlagen, ausarbeiten, pruefen, design, bild, release, doku)
        --entwickelt-mit <KI>          Nur rb pruefen: womit gebaut wurde, falls Relaybox es nicht weiß
        --trotzdem                     Nur rb start und rb claude|codex|agy|copilot: auch starten, wenn
                                       jemand anderes oder der Relaybox-Dienst gerade am Vorhaben baut
                                       (sonst fragt rb)
        rb --version                   Fassung anzeigen

    """
}
