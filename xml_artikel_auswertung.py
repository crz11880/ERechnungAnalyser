#!/usr/bin/env python3
"""Aggregiert Artikelpositionen aus XML-Dateien in eine CSV.

Das Skript durchsucht rekursiv alle XML-Dateien unterhalb eines Eingabeordners,
liest Artikelpositionen mit heuristischen Feldnamen und aggregiert gleiche
Positionen (Lieferant + Artikel + ATN + Beschreibung).
"""

from __future__ import annotations

import argparse
import csv
import re
from collections import defaultdict
from dataclasses import dataclass
from decimal import Decimal, InvalidOperation
from pathlib import Path
from typing import Dict, Iterable, Iterator, Optional, Tuple
import xml.etree.ElementTree as ET


# Alias-Listen fuer unterschiedliche XML-Benennungen
SUPPLIER_ALIASES = {
    "lieferant",
    "lieferantenname",
    "supplier",
    "vendor",
    "anbieter",
    "hersteller",
}

ARTICLE_ALIASES = {
    "artikel",
    "artikelnr",
    "artikelnummer",
    "article",
    "item",
    "itemno",
    "part",
    "partnumber",
    "product",
    "produkt",
}

QTY_ALIASES = {
    "menge",
    "anzahl",
    "qty",
    "quantity",
    "stueckzahl",
    "stuckzahl",
    "pieces",
}

ATN_ALIASES = {
    "atn",
    "ean",
    "gtin",
    "sku",
}

DESCRIPTION_ALIASES = {
    "beschreibung",
    "bezeichnung",
    "description",
    "desc",
    "name",
    "titel",
}

TOTAL_ALIASES = {
    "gesamtpreis",
    "total",
    "totalprice",
    "betrag",
    "summe",
    "lineamount",
    "positionspreis",
}

UNIT_ALIASES = {
    "einzelpreis",
    "preis",
    "unitprice",
    "price",
    "netprice",
}

POSITION_TAG_HINTS = {
    "position",
    "positions",
    "item",
    "artikel",
    "article",
    "line",
    "row",
    "zeile",
}

EINVOICE_LINE_TAGS = {
    "invoiceline",  # UBL
    "creditnoteline",  # UBL credit note
    "includedsupplychaintradelineitem",  # CII
}


@dataclass(frozen=True)
class AggregateKey:
    supplier: str
    article: str
    atn: str
    description: str


@dataclass
class AggregateValue:
    quantity: Decimal = Decimal("0")
    total: Decimal = Decimal("0")


def normalize_tag(tag: str) -> str:
    """Entfernt Namespace und normalisiert den Tag fuer Alias-Matching."""
    raw = tag.split("}")[-1].lower()
    return re.sub(r"[^a-z0-9]", "", raw)


def find_first_descendant_text(elem: ET.Element, tags: Iterable[str]) -> str:
    tag_set = set(tags)
    for node in elem.iter():
        if normalize_tag(node.tag) in tag_set:
            text = normalize_text(node.text)
            if text:
                return text
    return ""


def find_nested_text(elem: ET.Element, parent_tags: Iterable[str], child_tags: Iterable[str]) -> str:
    parent_set = set(parent_tags)
    child_set = set(child_tags)
    for parent in elem.iter():
        if normalize_tag(parent.tag) not in parent_set:
            continue
        for child in parent.iter():
            if normalize_tag(child.tag) in child_set:
                text = normalize_text(child.text)
                if text:
                    return text
    return ""


def normalize_text(value: Optional[str]) -> str:
    if value is None:
        return ""
    return " ".join(value.split()).strip()


def parse_decimal(raw: Optional[str]) -> Optional[Decimal]:
    if not raw:
        return None

    cleaned = raw.strip()
    # Entfernt Waehrung/sonstige Zeichen, laesst Vorzeichen und Trennzeichen stehen
    cleaned = re.sub(r"[^0-9,.-]", "", cleaned)
    if not cleaned:
        return None

    # Deutsche und internationale Zahlformate tolerieren
    if "," in cleaned and "." in cleaned:
        if cleaned.rfind(",") > cleaned.rfind("."):
            cleaned = cleaned.replace(".", "").replace(",", ".")
        else:
            cleaned = cleaned.replace(",", "")
    elif "," in cleaned:
        cleaned = cleaned.replace(",", ".")

    try:
        return Decimal(cleaned)
    except InvalidOperation:
        return None


def first_match(values: Dict[str, str], aliases: Iterable[str]) -> str:
    for alias in aliases:
        if alias in values and values[alias]:
            return values[alias]
    return ""


def collect_direct_child_texts(elem: ET.Element) -> Dict[str, str]:
    data: Dict[str, str] = {}
    for child in list(elem):
        key = normalize_tag(child.tag)
        text = normalize_text(child.text)
        if key and text:
            data[key] = text
    return data


def find_supplier(root: ET.Element) -> str:
    # E-Rechnung bevorzugt: CII/UBL Party-Strukturen
    supplier = find_nested_text(
        root,
        {"sellertradeparty", "accountingsupplierparty", "sellerparty", "vendorparty"},
        {"name", "registrationname"},
    )
    if supplier:
        return supplier

    # Prioritaet: direkte Root-Kinder, danach erster Treffer im Dokument
    root_data = collect_direct_child_texts(root)
    supplier = first_match(root_data, SUPPLIER_ALIASES)
    if supplier:
        return supplier

    for elem in root.iter():
        tag = normalize_tag(elem.tag)
        if tag in SUPPLIER_ALIASES:
            text = normalize_text(elem.text)
            if text:
                return text
    return "Unbekannt"


def looks_like_position(elem: ET.Element, direct_data: Dict[str, str]) -> bool:
    tag_hint = normalize_tag(elem.tag) in POSITION_TAG_HINTS

    has_articleish = any(alias in direct_data for alias in ARTICLE_ALIASES | ATN_ALIASES)
    has_qty = any(alias in direct_data for alias in QTY_ALIASES)
    has_price = any(alias in direct_data for alias in TOTAL_ALIASES | UNIT_ALIASES)

    # Positionen sind meist benannte Positionstags oder enthalten typische Felder
    return tag_hint or (has_articleish and (has_qty or has_price))


def iter_positions(root: ET.Element) -> Iterator[Dict[str, str]]:
    for elem in root.iter():
        direct_data = collect_direct_child_texts(elem)
        if not direct_data:
            continue
        if looks_like_position(elem, direct_data):
            yield direct_data


def extract_einvoice_rows(root: ET.Element, fallback_supplier: str) -> Iterator[Tuple[AggregateKey, Decimal, Decimal]]:
    """Extrahiert Positionen aus UBL/CII E-Rechnungen."""
    for elem in root.iter():
        if normalize_tag(elem.tag) not in EINVOICE_LINE_TAGS:
            continue

        supplier = (
            find_nested_text(
                root,
                {"sellertradeparty", "accountingsupplierparty", "sellerparty", "vendorparty"},
                {"name", "registrationname"},
            )
            or fallback_supplier
        )

        article = (
            find_nested_text(
                elem,
                {
                    "sellersitemidentification",
                    "buyersitemidentification",
                    "standarditemidentification",
                    "specifiedtradeproduct",
                },
                {"id", "sellersassignedid", "buyersassignedid", "globalid"},
            )
            or find_first_descendant_text(
                elem,
                {
                    "sellersassignedid",
                    "buyersassignedid",
                    "itemid",
                    "itemno",
                    "partnumber",
                },
            )
        )

        atn = find_first_descendant_text(elem, {"atn", "globalid", "gtin", "eanid", "sku"})
        description = find_first_descendant_text(
            elem,
            {
                "name",
                "description",
                "specifiedtradename",
                "itemname",
            },
        )

        quantity = parse_decimal(
            find_first_descendant_text(
                elem,
                {"invoicedquantity", "billedquantity", "quantity", "basisquantity", "basequantity"},
            )
        ) or Decimal("1")

        total = parse_decimal(
            find_first_descendant_text(
                elem,
                {"lineextensionamount", "linetotalamount", "totalamount", "amount", "chargeamount"},
            )
        )

        if total is None:
            unit_price = parse_decimal(
                find_first_descendant_text(
                    elem,
                    {"priceamount", "netpriceproducttradeprice", "grosspriceproducttradeprice", "chargeamount"},
                )
            )
            total = unit_price * quantity if unit_price is not None else Decimal("0")

        if not article:
            article = atn or description or "(ohne Artikel)"

        key = AggregateKey(
            supplier=supplier or "Unbekannt",
            article=article,
            atn=atn,
            description=description,
        )
        yield key, quantity, total


def extract_row_values(position_data: Dict[str, str], fallback_supplier: str) -> Tuple[AggregateKey, Decimal, Decimal]:
    supplier = first_match(position_data, SUPPLIER_ALIASES) or fallback_supplier
    article = first_match(position_data, ARTICLE_ALIASES)
    atn = first_match(position_data, ATN_ALIASES)
    description = first_match(position_data, DESCRIPTION_ALIASES)

    quantity = parse_decimal(first_match(position_data, QTY_ALIASES)) or Decimal("1")
    total = parse_decimal(first_match(position_data, TOTAL_ALIASES))

    if total is None:
        unit_price = parse_decimal(first_match(position_data, UNIT_ALIASES))
        if unit_price is not None:
            total = unit_price * quantity
        else:
            total = Decimal("0")

    # Wenn keine Artikelnummer vorhanden ist, ATN oder Beschreibung als Fallback
    if not article:
        article = atn or description or "(ohne Artikel)"

    key = AggregateKey(
        supplier=supplier or "Unbekannt",
        article=article,
        atn=atn,
        description=description,
    )
    return key, quantity, total


def aggregate_xml_files(input_dir: Path) -> Dict[AggregateKey, AggregateValue]:
    aggregates: Dict[AggregateKey, AggregateValue] = defaultdict(AggregateValue)

    xml_files = sorted(input_dir.rglob("*.xml"))
    if not xml_files:
        raise FileNotFoundError(f"Keine XML-Dateien gefunden unter: {input_dir}")

    for xml_path in xml_files:
        try:
            tree = ET.parse(xml_path)
            root = tree.getroot()
        except ET.ParseError as exc:
            print(f"Warnung: Datei uebersprungen (ungueltiges XML): {xml_path} ({exc})")
            continue

        supplier = find_supplier(root)

        used_einvoice_rows = False
        for key, qty, total in extract_einvoice_rows(root, supplier):
            used_einvoice_rows = True
            aggregates[key].quantity += qty
            aggregates[key].total += total

        # Fallback fuer XMLs ausserhalb von UBL/CII oder falls keine Position erkannt wurde
        if not used_einvoice_rows:
            for pos_data in iter_positions(root):
                key, qty, total = extract_row_values(pos_data, supplier)
                aggregates[key].quantity += qty
                aggregates[key].total += total

    return aggregates


def write_csv(output_path: Path, aggregates: Dict[AggregateKey, AggregateValue]) -> None:
    output_path.parent.mkdir(parents=True, exist_ok=True)

    with output_path.open("w", newline="", encoding="utf-8-sig") as handle:
        writer = csv.writer(handle, delimiter=";")
        writer.writerow(["Lieferant", "Artikel", "Stueckzahl", "ATN", "Beschreibung", "Gesamtpreis"])

        for key in sorted(aggregates.keys(), key=lambda x: (x.supplier, x.article, x.atn, x.description)):
            value = aggregates[key]
            writer.writerow(
                [
                    key.supplier,
                    key.article,
                    f"{value.quantity.normalize():f}",
                    key.atn,
                    key.description,
                    f"{value.total.quantize(Decimal('0.01')):f}",
                ]
            )


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Aggregiert Artikel aus XML-Dateien in eine CSV.")
    parser.add_argument(
        "--input-dir",
        default=".",
        help="Ordner mit XML-Dateien (rekursiv, inkl. Unterordner). Standard: aktueller Ordner",
    )
    parser.add_argument(
        "--output",
        default="artikel_auswertung.csv",
        help="Ziel-CSV-Datei. Standard: artikel_auswertung.csv",
    )
    return parser


def main() -> int:
    parser = build_arg_parser()
    args = parser.parse_args()

    input_dir = Path(args.input_dir).resolve()
    output_path = Path(args.output).resolve()

    if not input_dir.exists() or not input_dir.is_dir():
        print(f"Fehler: Eingabeordner existiert nicht oder ist kein Verzeichnis: {input_dir}")
        return 1

    try:
        aggregates = aggregate_xml_files(input_dir)
    except FileNotFoundError as exc:
        print(f"Fehler: {exc}")
        return 1

    write_csv(output_path, aggregates)
    print(f"CSV erstellt: {output_path}")
    print(f"Positionen (aggregiert): {len(aggregates)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
