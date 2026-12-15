#!/bin/bash
# Сборка отчёта в PDF: report.md -> HTML -> PDF (headless Chrome)
# Использование: ./build-pdf.sh
set -e
cd "$(dirname "$0")"

# 1. Markdown -> HTML
python3 - <<'EOF'
import markdown
src = open('report.md', encoding='utf-8').read()
body = markdown.markdown(src, extensions=['tables', 'fenced_code'])
css = """
@page { size: A4; margin: 16mm 14mm 18mm 14mm; }
* { box-sizing: border-box; }
body { font-family: 'Helvetica Neue', Arial, sans-serif; font-size: 11pt; line-height: 1.45; color: #1a1a1a; margin: 0; }
h1 { font-size: 17pt; border-bottom: 2px solid #2b6cb0; padding-bottom: 6px; color: #1a365d; }
h2 { font-size: 13.5pt; color: #2c5282; margin-top: 18pt; border-bottom: 1px solid #cbd5e0; padding-bottom: 3px; }
code { font-family: Menlo, monospace; font-size: 8.6pt; background: #edf2f7; padding: 1px 3px; border-radius: 3px; }
pre { background: #1e1e2e; color: #cdd6f4; padding: 9px 11px; border-radius: 6px; overflow: hidden; }
pre code { background: none; color: inherit; font-size: 8.2pt; white-space: pre-wrap; word-break: break-word; padding: 0; }
table { border-collapse: collapse; width: 100%; font-size: 9.5pt; }
th, td { border: 1px solid #cbd5e0; padding: 4px 7px; text-align: left; }
th { background: #edf2f7; }
img { max-width: 100%; border: 1px solid #cbd5e0; border-radius: 4px; margin: 4px 0; }
em { color: #4a5568; }
"""
html = f"<!DOCTYPE html><html><head><meta charset='utf-8'><style>{css}</style></head><body>{body}</body></html>"
open('_pdf.html', 'w', encoding='utf-8').write(html)
EOF

# 2. HTML -> PDF
"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" \
  --headless=new --disable-gpu \
  --user-data-dir=/tmp/chrome-pdf \
  --no-pdf-header-footer \
  --virtual-time-budget=15000 \
  --print-to-pdf="$PWD/отчет.pdf" \
  "file://$PWD/_pdf.html" 2>/dev/null

rm -f _pdf.html
echo "Готово: $(dirname "$0")/отчет.pdf"
