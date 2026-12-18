#!/usr/bin/env python3
"""Create data/ct_hs.tsv and data/ct_mm.tsv (CollecTRI TF-target networks).

The app needs these files but they are not part of the Zenodo data.
processing_collectri.R builds them with OmnipathR::collectri(), but that
function is not available for the R 4.2 / Bioconductor 3.16 stack used in the
DiReG image. This script queries the OmniPath web service directly and applies
the same processing as processing_collectri.R (complex renaming, de-duplication,
confidence levels A-D and signed mode of regulation).

Note: OmniPath serves the current CollecTRI release, which can differ slightly
from the release used for the DiReG publication.

Usage: python3 collectri_from_omnipath_web.py [OUTPUT_DIR]   (default: app/data)
Only the Python standard library is used.
"""

import csv
import io
import os
import sys
import urllib.request

URL = ("https://omnipathdb.org/interactions?datasets=collectri&genesymbols=yes"
       "&organisms={taxid}&fields=sources,references,curation_effort"
       "&license=academic&format=tsv")

ORGANISMS = {"ct_hs.tsv": 9606, "ct_mm.tsv": 10090}  # human, mouse

COLUMNS = ["source", "target", "is_stimulation", "is_inhibition", "n_references",
           "n_resources", "confidence", "mor_value", "mor"]

MOR_BY_CONFIDENCE = {"A": 1, "B": 0.5, "C": 0.33, "D": 0.25}


def fetch(taxid):
    with urllib.request.urlopen(URL.format(taxid=taxid), timeout=300) as resp:
        return resp.read().decode("utf-8")


def confidence(n_resources, n_references):
    if n_resources >= 3 and n_references >= 3:
        return "A"
    if n_resources >= 3 or n_references >= 3:
        return "B"
    if n_resources >= 2 or n_references >= 2:
        return "C"
    return "D"


def process(tsv_text):
    csv.field_size_limit(10**9)
    interactions, complexes = [], []
    for r in csv.DictReader(io.StringIO(tsv_text), delimiter="\t"):
        is_complex = "COMPLEX" in r["source"]
        source = r["source_genesymbol"]
        if is_complex:
            if "JUN" in source or "FOS" in source:
                source = "AP1"
            elif "REL" in source or "NFKB" in source:
                source = "NFKB"
        row = {
            "source": source,
            "target": r["target_genesymbol"],
            "is_stimulation": r["is_stimulation"] == "True",
            "is_inhibition": r["is_inhibition"] == "True",
            "n_resources": len([s for s in r["sources"].split(";") if s]),
            # count distinct PubMed IDs across resources
            "n_references": len({ref.split(":")[-1] for ref in r["references"].split(";") if ref}),
        }
        (complexes if is_complex else interactions).append(row)

    seen, result = set(), []
    for row in interactions + complexes:  # same order as bind_rows() in the R script
        key = (row["source"], row["target"])
        if key in seen:
            continue
        seen.add(key)
        conf = confidence(row["n_resources"], row["n_references"])
        mor_value = MOR_BY_CONFIDENCE[conf]
        row.update(confidence=conf, mor_value=mor_value,
                   mor=mor_value if row["is_stimulation"] else -mor_value)
        result.append(row)
    return result


def write(rows, path):
    with open(path, "w") as f:
        f.write("\t".join(COLUMNS) + "\n")
        for row in rows:
            f.write("\t".join(str(row[c]).upper() if isinstance(row[c], bool) else str(row[c])
                              for c in COLUMNS) + "\n")


def main():
    out_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join("app", "data")
    os.makedirs(out_dir, exist_ok=True)
    for filename, taxid in ORGANISMS.items():
        print(f"Fetching CollecTRI for taxon {taxid} from OmniPath...")
        rows = process(fetch(taxid))
        path = os.path.join(out_dir, filename)
        write(rows, path)
        print(f"  wrote {len(rows)} interactions to {path}")


if __name__ == "__main__":
    main()
