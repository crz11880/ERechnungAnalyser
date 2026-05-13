# XML Artikel Auswertung

Dieses Tool liest rekursiv alle XML-Dateien in einem Ordner (inkl. Unterordner) und erzeugt eine aggregierte CSV.

Fokus: E-Rechnungsformate (z. B. XRechnung / ZUGFeRD XML, UBL und CII).

## Ergebnisfelder

Die CSV enthaelt:

- Lieferant
- Artikel
- Stueckzahl (aufsummiert)
- ATN
- Beschreibung
- Gesamtpreis (aufsummiert)

Wenn ein Artikel in mehreren Dateien oder mehrfach in einer Datei vorkommt, wird zusammengefasst nach:

- Lieferant
- Artikel
- ATN
- Beschreibung

## Nutzung

Voraussetzung: Python 3.9+

```powershell
python .\xml_artikel_auswertung.py --input-dir "C:\Pfad\zu\deinem\xml-ordner" --output "C:\Pfad\ausgabe\artikel_auswertung.csv"
```

Wenn du das Skript im gleichen Ordner wie deine XML-Dateien startest, reicht auch:

```powershell
python .\xml_artikel_auswertung.py
```

Standard-Ausgabedatei: `artikel_auswertung.csv`

## Hinweise

- CSV-Trennzeichen ist `;` (Excel-freundlich fuer DE).
- Ungueltige XML-Dateien werden mit Warnung uebersprungen.
- Das Skript nutzt zuerst E-Rechnungsstrukturen (UBL/CII) und faellt dann auf heuristische Feldnamen zurueck.
