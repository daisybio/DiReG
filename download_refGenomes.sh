#!/bin/sh
# Download reference genomes used by DiReG's motif enrichment (AME).
#
# Usage: ./download_refGenomes.sh [OUTPUT_DIR] [GENOME ...]
#   OUTPUT_DIR  target folder (default: current directory; DiReG expects app/refGenome)
#   GENOME      subset of: hg38 hg19 mm10 mm39 GRCh37 GRCh38 GRCm38 GRCm39
#               (default: all, ~20 GB unpacked)
#
# Each genome ends up as <GENOME>.fa. Genomes that already exist are skipped.
# A .fai index is created with samtools if available; otherwise bedtools
# creates it automatically the first time the genome is used.

set -eu

ALL_GENOMES="hg38 hg19 mm10 mm39 GRCh37 GRCh38 GRCm38 GRCm39"

OUTPUT_DIR="${1:-.}"
[ $# -gt 0 ] && shift
GENOMES="${*:-$ALL_GENOMES}"

genome_url() {
  case "$1" in
    hg38)   echo "https://hgdownload.soe.ucsc.edu/goldenPath/hg38/bigZips/hg38.fa.gz" ;;
    hg19)   echo "https://hgdownload.soe.ucsc.edu/goldenPath/hg19/bigZips/hg19.fa.gz" ;;
    mm10)   echo "https://hgdownload.soe.ucsc.edu/goldenPath/mm10/bigZips/mm10.fa.gz" ;;
    mm39)   echo "https://hgdownload.soe.ucsc.edu/goldenPath/mm39/bigZips/mm39.fa.gz" ;;
    GRCh37) echo "https://ftp.ensembl.org/pub/release-75/fasta/homo_sapiens/dna/Homo_sapiens.GRCh37.75.dna.primary_assembly.fa.gz" ;;
    GRCh38) echo "https://ftp.ensembl.org/pub/release-110/fasta/homo_sapiens/dna/Homo_sapiens.GRCh38.dna.primary_assembly.fa.gz" ;;
    GRCm38) echo "https://ftp.ensembl.org/pub/release-100/fasta/mus_musculus/dna/Mus_musculus.GRCm38.dna.primary_assembly.fa.gz" ;;
    GRCm39) echo "https://ftp.ensembl.org/pub/release-110/fasta/mus_musculus/dna/Mus_musculus.GRCm39.dna.primary_assembly.fa.gz" ;;
    *) echo "Unknown genome: $1 (expected one of: $ALL_GENOMES)" >&2; exit 1 ;;
  esac
}

command -v curl >/dev/null 2>&1 || { echo "curl is required" >&2; exit 1; }

# validate names before downloading anything
for g in $GENOMES; do genome_url "$g" >/dev/null; done

mkdir -p "$OUTPUT_DIR"
cd "$OUTPUT_DIR"
echo "Downloading reference genomes to: $(pwd)"

for g in $GENOMES; do
  if [ -s "$g.fa" ]; then
    echo "[$g] $g.fa already exists, skipping"
    continue
  fi

  url=$(genome_url "$g")
  echo "[$g] downloading $url"
  curl -fL -C - --retry 10 --retry-delay 5 --retry-all-errors -o "$g.fa.gz" "$url"

  echo "[$g] unpacking..."
  gunzip -c "$g.fa.gz" > "$g.fa.tmp"
  mv "$g.fa.tmp" "$g.fa"
  rm "$g.fa.gz"

  if command -v samtools >/dev/null 2>&1; then
    echo "[$g] indexing with samtools..."
    samtools faidx "$g.fa"
  fi
  echo "[$g] done"
done

echo "Reference genomes in $(pwd):"
ls -lh ./*.fa 2>/dev/null || true
