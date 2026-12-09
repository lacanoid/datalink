"""Tiny sequence diagram -> SVG generator, in the style of the datalink docs.

participants: list of (id, label, kind); kind picks the colours.
steps:
  ('m', a, b, text, style)   message from a to b; style: '' | 'dash' | 'err' | 'dl'
  ('note', a, text[, b])     note box on a's lifeline (or spanning a..b)
  ('sep', text, kind)        horizontal divider across the diagram
text: lines separated by \n; a line starting with ` is set in monospace.
"""
from xml.sax.saxutils import escape

KIND = {
    'app': ('#f4f4f4', '#888888', '#222222'),
    'db':  ('#dce8f5', '#3b6ea8', '#1d3f66'),
    'dl':  ('#dff0e2', '#3f8a4f', '#245a30'),
    'ff':  ('#fff3c4', '#b8894a', '#7a5520'),
    'fs':  ('#f6ead6', '#b8894a', '#7a5520'),
    'err': ('#f8d7d3', '#c0392b', '#8e2a20'),
}
LINE = 16


def lines(text):
    out = []
    for l in text.split('\n'):
        if l.startswith('`'):
            out.append(('m', l[1:]))
        else:
            out.append(('s', l))
    return out


def tspan_width(kind, s):
    return len(s) * (7.0 if kind == 'm' else 7.1)


def text_block(x, y, text, anchor='middle', color='#222', italic=False):
    r = []
    for i, (k, s) in enumerate(lines(text)):
        cls = 'm' if k == 'm' else ('n' if italic else 's')
        r.append(f'<text x="{x}" y="{y + i * LINE}" text-anchor="{anchor}" class="{cls}" fill="{color}">{escape(s)}</text>')
    return '\n'.join(r)


def seq(path, title, participants, steps, gap=200, width=None):
    n = len(participants)
    left = 30
    xs = {p[0]: left + gap / 2 + i * gap for i, p in enumerate(participants)}
    W = width or int(left * 2 + gap * n)
    body = []
    y = 70 if title else 30
    head_top = y
    # participant heads
    for pid, label, kind in participants:
        fill, stroke, fg = KIND[kind]
        x = xs[pid]
        body.append(f'<rect x="{x - gap / 2 + 12}" y="{y}" width="{gap - 24}" height="40" rx="8" fill="{fill}" stroke="{stroke}" stroke-width="1.4"/>')
        nl = len(lines(label))
        body.append(text_block(x, y + 25 - (nl - 1) * 8, label, color=fg).replace('class="s"', 'class="h"').replace('class="m"', 'class="h"'))
    y += 64
    life_top = y - 24
    for st in steps:
        t = st[0]
        if t == 'm':
            _, a, b, text, style = (st + ('',))[:5]
            nl = len(lines(text))
            y += nl * LINE
            x1, x2 = xs[a], xs[b]
            col = {'err': '#c0392b', 'dl': '#3f8a4f'}.get(style, '#444444')
            mk = {'err': 'r', 'dl': 'g'}.get(style, 'a')
            dash = ' stroke-dasharray="6 4"' if style == 'dash' else ''
            if a == b:
                body.append(f'<path d="M{x1} {y} h40 v18 h-38" fill="none" stroke="{col}"{dash} marker-end="url(#{mk})"/>')
                body.append(text_block(x1 + 48, y - nl * LINE + 13, text, anchor='start', color='#222'))
                y += 30
            else:
                d = 1 if x2 > x1 else -1
                body.append(f'<path d="M{x1 + d * 4} {y} H{x2 - d * 6}" stroke="{col}" stroke-width="1.3"{dash} marker-end="url(#{mk})"/>')
                tc = '#8e2a20' if style == 'err' else ('#245a30' if style == 'dl' else '#222')
                body.append(text_block((x1 + x2) / 2, y - nl * LINE + 9, text, color=tc))
                y += 22
        elif t == 'note':
            a, text = st[1], st[2]
            b = st[3] if len(st) > 3 else a
            xa, xb = min(xs[a], xs[b]), max(xs[a], xs[b])
            ls = lines(text)
            w = max(max(tspan_width(k, s) for k, s in ls) + 24, 120)
            if xb - xa + gap - 40 > w:
                w = xb - xa + gap - 40
            cx = (xa + xb) / 2
            h = len(ls) * LINE + 12
            body.append(f'<rect x="{cx - w / 2}" y="{y}" width="{w}" height="{h}" rx="4" fill="#fffbe6" stroke="#b8894a"/>')
            body.append('<g class="plain">' + text_block(cx, y + 18, text) + '</g>')
            y += h + 14
        elif t == 'sep':
            text, kind = st[1], st[2]
            col = KIND[kind][1]
            y += 8
            body.append(f'<path d="M{left - 15} {y} H{W - 15}" stroke="{col}" stroke-width="1.5" stroke-dasharray="7 4"/>')
            body.append(f'<text x="{W - 20}" y="{y - 6}" text-anchor="end" class="n" fill="{KIND[kind][2]}">{escape(text)}</text>')
            y += 22
    y += 10
    lifelines = ''.join(f'<path d="M{xs[p[0]]} {life_top} V{y}" stroke="#bbbbbb" stroke-dasharray="2 4"/>' for p in participants)
    H = int(y + 20)
    svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="DejaVu Sans, Arial, sans-serif">
  <defs>
    <marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0 0 L10 5 L0 10 z" fill="#444444"/></marker>
    <marker id="g" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0 0 L10 5 L0 10 z" fill="#3f8a4f"/></marker>
    <marker id="r" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto"><path d="M0 0 L10 5 L0 10 z" fill="#c0392b"/></marker>
  </defs>
  <style>
    .h{{font-size:13.5px;font-weight:bold}}
    .s{{font-size:12.5px}}
    .m{{font-family:DejaVu Sans Mono, monospace;font-size:12px}}
    .n{{font-size:11.5px;font-style:italic}}
    .s,.m,.n{{stroke:#ffffff;stroke-width:4px;stroke-linejoin:round;paint-order:stroke}}
    .plain text, .h{{stroke:none}}
  </style>
  <rect width="{W}" height="{H}" fill="#ffffff"/>
  {f'<text x="20" y="32" font-size="14" font-weight="bold">{escape(title)}</text>' if title else ''}
  {lifelines}
  {chr(10).join(body)}
</svg>
'''
    open(path, 'w').write(svg)
