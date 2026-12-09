#!/usr/bin/env python3
"""Generate test/transparency.pdf: a one-page A4 PDF using the features that
break the HP M252dw's built-in PDF interpreter (transparency group, soft mask,
constant alpha). Used by the CI smoke test; regenerate with:

    python3 test/make-transparency-pdf.py > test/transparency.pdf
"""
import sys
import zlib

W, H = 595, 842

content = b"""
q
/GS1 gs
1 0 0 rg 72 600 300 150 re f
0 0 1 rg 222 520 300 150 re f
Q
q
/GS2 gs
0 0.6 0 rg 100 300 400 150 re f
Q
BT /F1 28 Tf 72 780 Td (cups-relay transparency test) Tj ET
BT /F1 14 Tf 72 250 Td (Overlapping rectangles use constant alpha; the green one a soft mask.) Tj ET
"""

smask_content = b"""
q
0.5 g 0 0 595 842 re f
1 g 150 330 300 90 re f
Q
"""

objs = []


def add(body):
    objs.append(body)
    return len(objs)


def stream(dict_extra, data):
    z = zlib.compress(data)
    return b"<< /Length %d /Filter /FlateDecode %s >>\nstream\n" % (len(z), dict_extra) + z + b"\nendstream"


catalog = add(None)
pages = add(None)
font = add(b"<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
smask_form = add(stream(
    b"/Type /XObject /Subtype /Form /BBox [0 0 %d %d] /Group << /S /Transparency /CS /DeviceGray >>" % (W, H),
    smask_content))
gs1 = add(b"<< /Type /ExtGState /ca 0.5 /CA 0.5 /BM /Multiply >>")
gs2 = add(b"<< /Type /ExtGState /SMask << /Type /Mask /S /Luminosity /G %d 0 R >> >>" % smask_form)
contents = add(stream(b"", content))
page = add(
    b"<< /Type /Page /Parent %d 0 R /MediaBox [0 0 %d %d] /Contents %d 0 R "
    b"/Group << /S /Transparency /CS /DeviceRGB /I true >> "
    b"/Resources << /Font << /F1 %d 0 R >> /ExtGState << /GS1 %d 0 R /GS2 %d 0 R >> >> >>"
    % (pages, W, H, contents, font, gs1, gs2))
objs[catalog - 1] = b"<< /Type /Catalog /Pages %d 0 R >>" % pages
objs[pages - 1] = b"<< /Type /Pages /Kids [%d 0 R] /Count 1 >>" % page

out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
offsets = []
for i, body in enumerate(objs, 1):
    offsets.append(len(out))
    out += b"%d 0 obj\n" % i + body + b"\nendobj\n"
xref = len(out)
out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1)
for off in offsets:
    out += b"%010d 00000 n \n" % off
out += b"trailer\n<< /Size %d /Root %d 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, catalog, xref)
sys.stdout.buffer.write(out)
