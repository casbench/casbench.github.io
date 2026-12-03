"""A minimal XLSX (Office Open XML spreadsheet) writer, standard library only, for the bench tables of the site.

    write_xlsx(path, sheet_name, header, rows, freeze_cols=2, status_fills={...})

`rows` are lists of cells; a cell is None (empty), a number, a string, or a tuple (value, url) for a cell that links to
a page. The first row is the header, frozen together with the first `freeze_cols` columns, with an autofilter. Every
string cell whose value is a key of `status_fills` is coloured by a conditional format (one rule per status, over the
whole table), so that a filtered or edited copy keeps its colours. Two writes of the same table give the same bytes.
"""
import re
import zipfile
from xml.sax.saxutils import escape

_DATE = (2026, 1, 1, 0, 0, 0)    # fixed member dates: the same table gives the same file
_NS = 'xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"'
_NS_R = 'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"'
_REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
_PKG = "http://schemas.openxmlformats.org/package/2006/relationships"
_CTRL = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f]")


def col_name(i):
    """0 -> A, 25 -> Z, 26 -> AA."""
    s = ""
    i += 1
    while i:
        i, r = divmod(i - 1, 26)
        s = chr(65 + r) + s
    return s


def _text(v):
    return escape(_CTRL.sub("", str(v))[:32767])


def _cell(ref, value, style):
    s = f' s="{style}"' if style else ""
    if value is None or value == "":
        return f'<c r="{ref}"{s}/>' if style else ""
    if isinstance(value, bool):
        value = str(value).lower()
    if isinstance(value, (int, float)):
        if value != value or value in (float("inf"), float("-inf")):
            return f'<c r="{ref}"{s}/>' if style else ""
        return f'<c r="{ref}"{s}><v>{value!r}</v></c>'
    return f'<c r="{ref}"{s} t="inlineStr"><is><t xml:space="preserve">{_text(value)}</t></is></c>'


def sheet_xml(header, rows, freeze_cols, status_fills, widths):
    ncols = max([len(header)] + [len(r) for r in rows])
    last = col_name(ncols - 1)
    nrows = len(rows) + 1
    links = []           # (ref, url)
    out = [f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<worksheet {_NS} {_NS_R}>']
    out.append(f'<dimension ref="A1:{last}{nrows}"/>')
    top_left = f"{col_name(freeze_cols)}2"
    pane = (f'<pane xSplit="{freeze_cols}" ySplit="1" topLeftCell="{top_left}" activePane="bottomRight" state="frozen"/>'
            f'<selection pane="topRight"/><selection pane="bottomLeft"/>'
            f'<selection pane="bottomRight" activeCell="{top_left}" sqref="{top_left}"/>') if freeze_cols else (
            '<pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>'
            '<selection pane="bottomLeft" activeCell="A2" sqref="A2"/>')
    out.append(f'<sheetViews><sheetView workbookViewId="0">{pane}</sheetView></sheetViews>')
    out.append('<sheetFormatPr defaultRowHeight="15"/>')
    out.append("<cols>" + "".join(f'<col min="{i + 1}" max="{i + 1}" width="{w}" customWidth="1"/>'
                                  for i, w in enumerate(widths)) + "</cols>")
    out.append("<sheetData>")
    out.append('<row r="1">' + "".join(_cell(f"{col_name(j)}1", h, 1) for j, h in enumerate(header)) + "</row>")
    for i, row in enumerate(rows, 2):
        cells = []
        for j, v in enumerate(row):
            ref = f"{col_name(j)}{i}"
            if isinstance(v, tuple):
                v, url = v
                if url:
                    links.append((ref, url))
                cells.append(_cell(ref, v, 2 if url else 0))
            else:
                cells.append(_cell(ref, v, 0))
        out.append(f'<row r="{i}">' + "".join(cells) + "</row>")
    out.append("</sheetData>")
    out.append(f'<autoFilter ref="A1:{last}{nrows}"/>')
    if status_fills and nrows > 1:
        sq = f"A2:{last}{nrows}"
        out.append(f'<conditionalFormatting sqref="{sq}">')
        for k, status in enumerate(status_fills):
            out.append(f'<cfRule type="cellIs" dxfId="{k}" priority="{k + 1}" operator="equal">'
                       f'<formula>"{_text(status)}"</formula></cfRule>')
        out.append("</conditionalFormatting>")
    if links:
        out.append("<hyperlinks>" + "".join(f'<hyperlink ref="{ref}" r:id="rId{k}"/>'
                                            for k, (ref, _) in enumerate(links, 1)) + "</hyperlinks>")
    out.append('<pageMargins left="0.5" right="0.5" top="0.75" bottom="0.75" header="0.3" footer="0.3"/>')
    out.append("</worksheet>")
    rels = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="{_PKG}">'
            + "".join(f'<Relationship Id="rId{k}" Type="{_REL}/hyperlink" Target="{escape(url, {chr(34): "&quot;"})}" '
                      f'TargetMode="External"/>' for k, (_, url) in enumerate(links, 1))
            + "</Relationships>") if links else None
    return "".join(out), rels


def styles_xml(status_fills):
    """Cell styles: 0 plain, 1 header (bold, grey), 2 link (blue, underlined); one differential format per status."""
    dxfs = "".join(f'<dxf><font><color rgb="FF{fg}"/></font><fill><patternFill patternType="solid">'
                   f'<fgColor rgb="FF{bg}"/><bgColor rgb="FF{bg}"/></patternFill></fill></dxf>'
                   for fg, bg in status_fills.values())
    return (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<styleSheet {_NS}>'
            '<fonts count="3"><font><sz val="11"/><name val="Calibri"/></font>'
            '<font><b/><sz val="11"/><name val="Calibri"/></font>'
            '<font><u/><sz val="11"/><color rgb="FF1F5C99"/><name val="Calibri"/></font></fonts>'
            '<fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>'
            '<fill><patternFill patternType="solid"><fgColor rgb="FFE2E8F0"/><bgColor indexed="64"/></patternFill></fill></fills>'
            '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
            '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
            '<cellXfs count="3"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>'
            '<xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/>'
            '<xf numFmtId="0" fontId="2" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs>'
            '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>'
            f'<dxfs count="{len(status_fills)}">{dxfs}</dxfs></styleSheet>')


def write_xlsx(path, sheet_name, header, rows, freeze_cols=2, status_fills=None, widths=None):
    status_fills = status_fills or {}
    widths = widths or [12] * len(header)
    name = re.sub(r"[\[\]:*?/\\]", " ", sheet_name)[:31] or "Sheet1"
    sheet, rels = sheet_xml(header, rows, freeze_cols, status_fills, widths)
    files = {
        "[Content_Types].xml": (
            '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n'
            '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
            '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
            '<Default Extension="xml" ContentType="application/xml"/>'
            '<Override PartName="/xl/workbook.xml" '
            'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
            '<Override PartName="/xl/worksheets/sheet1.xml" '
            'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
            '<Override PartName="/xl/styles.xml" '
            'ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>'),
        "_rels/.rels": (
            f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="{_PKG}">'
            f'<Relationship Id="rId1" Type="{_REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>'),
        "xl/workbook.xml": (
            f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<workbook {_NS} {_NS_R}>'
            f'<sheets><sheet name="{_text(name)}" sheetId="1" r:id="rId1"/></sheets>'
            f'<definedNames><definedName name="_xlnm._FilterDatabase" localSheetId="0" hidden="1">'
            f"'{_text(name)}'!$A$1:${col_name(max(len(header), 1) - 1)}${len(rows) + 1}</definedName></definedNames>"
            "</workbook>"),
        "xl/_rels/workbook.xml.rels": (
            f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="{_PKG}">'
            f'<Relationship Id="rId1" Type="{_REL}/worksheet" Target="worksheets/sheet1.xml"/>'
            f'<Relationship Id="rId2" Type="{_REL}/styles" Target="styles.xml"/></Relationships>'),
        "xl/styles.xml": styles_xml(status_fills),
        "xl/worksheets/sheet1.xml": sheet,
    }
    if rels:
        files["xl/worksheets/_rels/sheet1.xml.rels"] = rels
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        for member, text in files.items():
            info = zipfile.ZipInfo(member, date_time=_DATE)
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            z.writestr(info, text.encode("utf-8"))
