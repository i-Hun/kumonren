#!/bin/bash
# Offline, against an already built sandbox image. No mounts or host services.
set -euo pipefail
command=$(cat <<'SMOKE'
python3 - <<'PYTHON'
import os
import subprocess
from pathlib import Path

from docx import Document
from docx.opc.constants import RELATIONSHIP_TYPE as RT
from docx.opc.oxml import serialize_part_xml
from docx.opc.packuri import PackURI
from docx.opc.part import Part
from docx.oxml import parse_xml
from docx.oxml.ns import nsdecls
from openpyxl import Workbook
from pptx import Presentation
from pptx.util import Inches

recipe = Path('/usr/local/share/kumonren/documents.md').read_text().split('```sh\n')[1].split('```')[0]

def extract(name):
    return subprocess.run(['bash', '-ec', recipe], env={**os.environ, 'FILE': name},
                          text=True, encoding='utf-8',
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT)

def expect(name, *strings):
    result = extract(name)
    assert result.returncode == 0, result.stdout
    at = 0
    for string in strings:  # in this order
        found = result.stdout.find(string, at)
        assert found >= 0, (name, string, result.stdout)
        at = found + len(string)

def pdf(name, text):
    stream = f'BT /F1 12 Tf 72 720 Td ({text}) Tj ET'
    objects = [
        '<< /Type /Catalog /Pages 2 0 R >>',
        '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
        '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R '
        '/Resources << /Font << /F1 5 0 R >> >> >>',
        f'<< /Length {len(stream)} >>\nstream\n{stream}\nendstream',
        '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    ]
    body, offsets = '%PDF-1.4\n', []
    for number, content in enumerate(objects, 1):
        offsets.append(len(body))
        body += f'{number} 0 obj\n{content}\nendobj\n'
    start = len(body)
    body += f'xref\n0 {len(objects) + 1}\n0000000000 65535 f \n'
    body += ''.join(f'{offset:010} 00000 n \n' for offset in offsets)
    body += f'trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{start}\n%%EOF\n'
    Path(name).write_bytes(body.encode('ascii'))

pdf('a.pdf', 'Quarterly report from a PDF')
expect('a.pdf', 'Quarterly report from a PDF')

document = Document()
document.add_paragraph('Первый абзац')
table = document.add_table(rows=1, cols=2)
table.cell(0, 0).text = 'Ячейка'
table.cell(0, 1).text = '42'
document.add_paragraph('Последний абзац')
def xml(body, tag='w:body'):
    return parse_xml(f'<{tag} {nsdecls("w")}>{body}</{tag}>')

def paragraph(text):
    return f'<w:p><w:r><w:t>{text}</w:t></w:r></w:p>'

inner = table.cell(0, 1).add_table(rows=1, cols=1)
inner.cell(0, 0).text = 'Вложенная таблица'
added = xml('<w:p><w:ins w:id="1" w:author="a"><w:r><w:t>Вставка с правкой</w:t></w:r></w:ins>'
            '<w:del w:id="2" w:author="a"><w:r><w:delText>Удалено</w:delText></w:r></w:del></w:p>'
            '<w:p><w:r><w:t>e</w:t><w:noBreakHyphen/><w:t>mail</w:t>'
            '<w:ptab/><w:t>post</w:t></w:r></w:p>'
            '<w:sdt><w:sdtContent>' + paragraph('Поле формы') + '</w:sdtContent></w:sdt>')
for element in list(added):
    document.element.body.sectPr.addprevious(element)
document.sections[0].header.paragraphs[0].text = 'Колонтитул'
notes = xml('<w:footnote w:id="1">' + paragraph('Сноска') + '</w:footnote>', 'w:footnotes')
document.part.relate_to(
    Part(PackURI('/word/footnotes.xml'),
         'application/vnd.openxmlformats-officedocument.wordprocessingml.footnotes+xml',
         serialize_part_xml(notes), document.part.package),
    RT.FOOTNOTES)
document.save('a.docx')
expect('a.docx', 'Первый абзац', 'Ячейка\t42 Вложенная таблица', 'Последний абзац',
       'Вставка с правкой', 'e-mail\tpost', 'Поле формы')
for string in ('## header\nКолонтитул', '## footnotes\nСноска'):
    assert string in extract('a.docx').stdout, extract('a.docx').stdout
assert 'Удалено' not in extract('a.docx').stdout

# A module next to the file is not imported.
Path('docx.py').write_text('raise SystemExit("imported from the current directory")')
expect('a.docx', 'Первый абзац')

book = Workbook()
book.active.title = 'Доходы'
book.active.append(['Месяц', 1200])
book.create_sheet('Расходы').append(['Аренда', None, 700])
book.save('a.xlsx')
expect('a.xlsx', 'Доходы', 'Месяц\t1200', 'Расходы', 'Аренда\t\t700')

deck = Presentation()
slide = deck.slides.add_slide(deck.slide_layouts[6])
box = lambda shapes, text: setattr(
    shapes.add_textbox(0, 0, Inches(3), Inches(1)).text_frame, 'text', text)
box(slide.shapes, 'Заголовок слайда')
box(slide.shapes.add_group_shape().shapes, 'Внутри группы')
cells = slide.shapes.add_table(1, 2, 0, 0, Inches(4), Inches(1)).table
cells.cell(0, 0).text = 'Итого'
cells.cell(0, 1).text = '7'
slide.notes_slide.notes_text_frame.text = 'Заметка докладчика'
box(deck.slides.add_slide(deck.slide_layouts[6]).shapes, 'Второй слайд')
deck.save('a.pptx')
expect('a.pptx', 'Slide 1', 'Заголовок слайда', 'Внутри группы', 'Итого\t7',
       'Заметка докладчика', 'Slide 2', 'Второй слайд')

Path('a.odt').write_bytes(b'')
unknown = extract('a.odt')
assert unknown.returncode != 0 and 'unsupported file type: .odt' in unknown.stdout, unknown.stdout
PYTHON
SMOKE
)
output=$(docker run --rm --pull=never --network none --read-only --cap-drop ALL \
  --security-opt no-new-privileges --pids-limit 512 --memory 1g --cpus 1 \
  --tmpfs /sandbox:uid=10001,gid=10001 --tmpfs /tmp:mode=1777 \
  "${1:-kumonren-sandbox}" run-command.sh 45 200000 "$command")
if [[ ${output##*$'\n'} != '0 0 0' ]]; then
  printf '%s\n' "$output" >&2
  exit 1
fi
echo 'documents smoke: ok'
