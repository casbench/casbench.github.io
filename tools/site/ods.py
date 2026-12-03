"""Deterministic, dependency-free OpenDocument spreadsheets for bench tables."""
import math
import zipfile
from xml.sax.saxutils import escape

_DATE = (2026, 1, 1, 0, 0, 0)
_MIME = 'application/vnd.oasis.opendocument.spreadsheet'
_NS = ('xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" '
       'xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0" '
       'xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" '
       'xmlns:style="urn:oasis:names:tc:opendocument:xmlns:style:1.0" '
       'xmlns:fo="urn:oasis:names:tc:opendocument:xmlns:xsl-fo-compatible:1.0" '
       'xmlns:xlink="http://www.w3.org/1999/xlink"')


def _xml(value):
    # XML 1.0 excludes control characters except tab and line breaks.
    text = ''.join(c for c in str(value) if ord(c) >= 32 or c in '\t\n\r')
    return escape(text, {'"': '&quot;'})


def write_ods(path, sheet_name, header, rows, status_fills=None):
    """Write the same cells and links as XLSX, preserving numeric times."""
    status_fills = status_fills or {}
    status_styles = {status: f'status{i}' for i, status in enumerate(status_fills)}
    styles = ['<style:style style:name="header" style:family="table-cell">'
              '<style:table-cell-properties fo:background-color="#E2E8F0"/>'
              '<style:text-properties fo:font-weight="bold"/></style:style>']
    for status, (fg, bg) in status_fills.items():
        styles.append(f'<style:style style:name="{status_styles[status]}" style:family="table-cell">'
                      f'<style:table-cell-properties fo:background-color="#{_xml(bg)}"/>'
                      f'<style:text-properties fo:color="#{_xml(fg)}"/></style:style>')

    def cell(value, header_cell=False):
        url = None
        if isinstance(value, tuple):
            value, url = value
        style = 'header' if header_cell else status_styles.get(value) if isinstance(value, str) else None
        attr = f' table:style-name="{style}"' if style else ''
        if value is None:
            return f'<table:table-cell{attr}/>'
        if isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value):
            return f'<table:table-cell{attr} office:value-type="float" office:value="{value}"><text:p>{value}</text:p></table:table-cell>'
        value = _xml(value)
        text = f'<text:a xlink:href="{_xml(url)}" xlink:type="simple">{value}</text:a>' if url else value
        return f'<table:table-cell{attr} office:value-type="string"><text:p>{text}</text:p></table:table-cell>'

    table_rows = ['<table:table-row>' + ''.join(cell(v, True) for v in header) + '</table:table-row>']
    table_rows.extend('<table:table-row>' + ''.join(cell(v) for v in row) + '</table:table-row>' for row in rows)
    content = (f'<?xml version="1.0" encoding="UTF-8"?><office:document-content {_NS} office:version="1.2">'
               f'<office:automatic-styles>{"".join(styles)}</office:automatic-styles><office:body><office:spreadsheet>'
               f'<table:table table:name="{_xml(sheet_name)}">{"".join(table_rows)}</table:table>'
               '</office:spreadsheet></office:body></office:document-content>')
    manifest = ('<?xml version="1.0" encoding="UTF-8"?>'
                '<manifest:manifest xmlns:manifest="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0" manifest:version="1.2">'
                f'<manifest:file-entry manifest:full-path="/" manifest:media-type="{_MIME}"/>'
                '<manifest:file-entry manifest:full-path="content.xml" manifest:media-type="text/xml"/>'
                '</manifest:manifest>')
    with zipfile.ZipFile(path, 'w') as archive:
        for name, data, compression in [('mimetype', _MIME, zipfile.ZIP_STORED),
                                        ('content.xml', content, zipfile.ZIP_DEFLATED),
                                        ('META-INF/manifest.xml', manifest, zipfile.ZIP_DEFLATED)]:
            info = zipfile.ZipInfo(name, _DATE)
            info.compress_type = compression
            archive.writestr(info, data.encode('utf-8'))
